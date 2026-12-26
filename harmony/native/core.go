package main

/*
#cgo LDFLAGS: -lnet_connection
#include <network/netmanager/net_connection.h>
#include <stdlib.h>

static int bindUnderlay(int fd, int netId) {
	NetConn_NetHandle network = { .netId = netId };
	return OH_NetConn_BindSocket(fd, &network);
}
*/
import "C"

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	mihomohttp "github.com/metacubex/http"
	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/common/convert"
	"github.com/metacubex/mihomo/common/utils"
	"github.com/metacubex/mihomo/component/ca"
	"github.com/metacubex/mihomo/component/dialer"
	"github.com/metacubex/mihomo/config"
	constant "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/executor"
	proxyListener "github.com/metacubex/mihomo/listener"
	"github.com/metacubex/mihomo/listener/inner"
	"github.com/metacubex/mihomo/listener/sing_tun"
	mihomolog "github.com/metacubex/mihomo/log"
	mihomorules "github.com/metacubex/mihomo/rules"
	rulecommon "github.com/metacubex/mihomo/rules/common"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
	"go.yaml.in/yaml/v3"
)

const maxProfile = 2 * 1024 * 1024
const outbound = "VELALINK-SELECTED"
const connectivityURL = "https://www.gstatic.com/generate_204"
const ipv4ProbeURL = "https://ipv4.icanhazip.com/"
const ipv6ProbeURL = "https://ipv6.icanhazip.com/"

var service struct {
	sync.Mutex
	listener *sing_tun.Listener
	fd       int
	policy   int
	options  options
	path     string
}

type options struct {
	DNS            []string          `json:"dns"`
	MTU            int               `json:"mtu"`
	NetID          int32             `json:"netId"`
	LogLevel       string            `json:"logLevel,omitempty"`
	DnsMode        string            `json:"dnsMode,omitempty"`
	DnsServers     []string          `json:"dnsServers,omitempty"`
	DnsFallback    []string          `json:"dnsFallback,omitempty"`
	DnsPolicies    map[string]string `json:"dnsPolicies,omitempty"`
	FakeIPFilter   []string          `json:"fakeIpFilter,omitempty"`
	Sniffer        bool              `json:"sniffer,omitempty"`
	TunStack       string            `json:"tunStack,omitempty"`
	MixedPort      int               `json:"mixedPort,omitempty"`
	ProfileNetwork bool              `json:"profileNetwork,omitempty"`
	Selections     map[string]string `json:"selections,omitempty"`
}

var logState struct {
	sync.Mutex
	file    *os.File
	cancel  func()
	session string
	size    int64
}

func trimLog(file *os.File, size int64) (int64, error) {
	if size < maxProfile {
		return size, nil
	}
	tail := make([]byte, maxProfile/2)
	n, err := file.ReadAt(tail, size-int64(len(tail)))
	if err != nil {
		return size, err
	}
	first := bytes.IndexByte(tail[:n], '\n')
	if first < 0 {
		first = n - 1
	}
	tail = tail[first+1 : n]
	if err := file.Truncate(0); err != nil {
		return size, err
	}
	n, err = file.Write(tail)
	return int64(n), err
}

// appendLog is called while logState is locked.
func appendLog(level, message string) {
	if logState.file == nil {
		return
	}
	if logState.size >= maxProfile {
		if info, err := logState.file.Stat(); err == nil {
			logState.size, _ = trimLog(logState.file, info.Size())
		}
	}
	line := time.Now().Format(time.RFC3339) + "\t" + logState.session + "\t" + level + " " +
		strings.ReplaceAll(message, "\n", "\\n") + "\n"
	n, _ := logState.file.WriteString(line)
	logState.size += int64(n)
}

func startLog(home string) {
	stopLog()
	path := filepath.Join(home, "logs.txt")
	_ = os.MkdirAll(home, 0o755)
	file, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR|os.O_APPEND, 0o600)
	if err != nil {
		return
	}
	sub := mihomolog.Subscribe()
	logState.Lock()
	logState.file = file
	logState.session = strconv.FormatInt(time.Now().UnixMilli(), 10)
	logState.size = 0
	if info, err := file.Stat(); err == nil {
		logState.size = info.Size()
	}
	logState.cancel = func() { mihomolog.UnSubscribe(sub) }
	logState.Unlock()
	go func() {
		for event := range sub {
			logState.Lock()
			if logState.file == file {
				appendLog(event.LogLevel.String(), event.Payload)
			}
			logState.Unlock()
		}
	}()
}

func stopLog() {
	logState.Lock()
	cancel := logState.cancel
	file := logState.file
	logState.cancel = nil
	logState.file = nil
	logState.Unlock()
	if cancel != nil {
		cancel()
	}
	if file != nil {
		_ = file.Close()
	}
}

func resolveLogLevel(level string) string {
	switch strings.ToLower(level) {
	case "debug", "info", "warning", "error", "silent":
		return strings.ToLower(level)
	default:
		return "info"
	}
}

func resolveTunStack(stack string) string {
	switch stack {
	case "system", "mixed", "gvisor":
		return stack
	default:
		return "gvisor"
	}
}

func validDNSServer(value string) bool {
	value = strings.TrimSpace(value)
	if value == "" || len(value) > 256 {
		return false
	}
	if _, err := netip.ParseAddr(value); err == nil {
		return true
	}
	return strings.Contains(value, "://")
}

func dnsConfig(opts options, policy int, target string, systemDNS []string) (map[string]any, error) {
	nameservers := append([]string{}, opts.DnsServers...)
	if len(nameservers) == 0 {
		if policy < 2 {
			nameservers = []string{"https://223.5.5.5/dns-query#" + target, "https://1.1.1.1/dns-query#" + target}
		} else {
			nameservers = systemDNS
		}
	}
	if len(nameservers) == 0 {
		return nil, errors.New("没有可用的 DNS 服务器")
	}
	for _, server := range nameservers {
		if !validDNSServer(server) {
			return nil, errors.New("DNS 服务器地址无效")
		}
	}
	for _, server := range opts.DnsFallback {
		if !validDNSServer(server) {
			return nil, errors.New("备用 DNS 地址无效")
		}
	}
	mode := "redir-host"
	if opts.DnsMode == "fake-ip" {
		mode = "fake-ip"
	}
	config := map[string]any{
		"enable": true, "ipv6": true, "enhanced-mode": mode,
		"nameserver": nameservers, "default-nameserver": systemDNS,
		"proxy-server-nameserver": systemDNS, "direct-nameserver": systemDNS,
	}
	if len(opts.DnsFallback) > 0 {
		config["fallback"] = opts.DnsFallback
	}
	if len(opts.DnsPolicies) > 0 {
		for _, server := range opts.DnsPolicies {
			if server != "system" && !validDNSServer(server) {
				return nil, errors.New("DNS 域名策略的服务器地址无效")
			}
		}
		config["nameserver-policy"] = opts.DnsPolicies
	}
	if len(opts.FakeIPFilter) > 0 {
		config["fake-ip-filter"] = opts.FakeIPFilter
	}
	return config, nil
}

func snifferConfig(enabled bool) map[string]any {
	return map[string]any{
		"enable": enabled, "override-destination": true,
		"sniffing": []string{"tls", "http", "quic"},
	}
}

type parsedProfile struct {
	Proxies        []map[string]any
	Groups         []map[string]any
	Rules          []string
	RuleProviders  map[string]any
	ProxyProviders map[string]any
	ProviderNodes  map[string][]string
	Providers      []providerInfo
	Raw            map[string]any
	Path           string
}

type providerInfo struct {
	Name      string `json:"name"`
	Count     int    `json:"count"`
	UpdatedAt int64  `json:"updatedAt,omitempty"`
}

type groupInfo struct {
	Name     string   `json:"name"`
	Type     string   `json:"type"`
	Members  []string `json:"members,omitempty"`
	Selected string   `json:"selected,omitempty"`
	Now      string   `json:"now,omitempty"`
}

var underlay atomic.Int32

func init() {
	dialer.DefaultSocketHook = func(_, _ string, socket syscall.RawConn) error {
		id := underlay.Load()
		if id <= 0 {
			return nil
		}
		var result C.int
		if err := socket.Control(func(fd uintptr) { result = C.bindUnderlay(C.int(fd), C.int(id)) }); err != nil {
			return err
		}
		if result != 0 {
			return fmt.Errorf("bind VPN outbound to physical network: %d", result)
		}
		return nil
	}
}

type flow struct {
	ID      string    `json:"id"`
	Host    string    `json:"host"`
	Address string    `json:"address"`
	Network string    `json:"network"`
	Rule    string    `json:"rule"`
	Chains  []string  `json:"chains"`
	Up      int64     `json:"up"`
	Down    int64     `json:"down"`
	Start   time.Time `json:"start"`
}

type reply struct {
	MixedPort     int               `json:"mixedPort,omitempty"`
	Error         string            `json:"error,omitempty"`
	Nodes         []string          `json:"nodes,omitempty"`
	NodeTypes     map[string]string `json:"nodeTypes,omitempty"`
	Up            int64             `json:"up"`
	Down          int64             `json:"down"`
	Total         int64             `json:"total"`
	Upload        int64             `json:"upload,omitempty"`
	Download      int64             `json:"download,omitempty"`
	Flows         []flow            `json:"flows,omitempty"`
	Count         int               `json:"count,omitempty"`
	Delays        map[string]int    `json:"delays,omitempty"`
	Groups        []groupInfo       `json:"groups,omitempty"`
	Providers     []providerInfo    `json:"providers,omitempty"`
	RuleCount     int               `json:"ruleCount,omitempty"`
	Skipped       int               `json:"skipped,omitempty"`
	PacketsIn     int64             `json:"packetsIn,omitempty"`
	PacketsOut    int64             `json:"packetsOut,omitempty"`
	VerifiedDelay int               `json:"verifiedDelay,omitempty"`
	SelectedGroup string            `json:"selectedGroup,omitempty"`
	Node          string            `json:"node,omitempty"`
	Lines         []string          `json:"lines,omitempty"`
	Next          int64             `json:"next,omitempty"`
	Size          int64             `json:"size,omitempty"`
	Reset         bool              `json:"reset,omitempty"`
}

func respond(result reply) *C.char {
	data, _ := json.Marshal(result)
	return C.CString(string(data))
}

func decodeSubscription(input string) (string, bool) {
	if input == "" || strings.Contains(input, ":") || strings.Contains(input, "{") || strings.Contains(input, "\n") {
		return "", false
	}
	encodings := []*base64.Encoding{
		base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding,
	}
	for _, encoding := range encodings {
		decoded, err := encoding.DecodeString(input)
		if err != nil {
			continue
		}
		text := strings.TrimSpace(string(decoded))
		if strings.Contains(text, "proxies:") || strings.Contains(text, "://") ||
			strings.HasPrefix(text, "{") || strings.HasPrefix(text, "[") {
			return text, true
		}
	}
	return "", false
}

func decodeBase64(value string) ([]byte, bool) {
	value = strings.TrimSpace(value)
	for _, encoding := range []*base64.Encoding{
		base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding,
	} {
		if decoded, err := encoding.DecodeString(value); err == nil {
			return decoded, true
		}
	}
	return nil, false
}

func shareText(value any) string {
	if value == nil {
		return ""
	}
	return fmt.Sprint(value)
}

func shareInt(value any) int {
	switch v := value.(type) {
	case int:
		return v
	case int64:
		return int(v)
	case float64:
		return int(v)
	case string:
		if parsed, err := strconv.Atoi(v); err == nil {
			return parsed
		}
	}
	return 0
}

func sharePort(value string) int {
	if port, err := strconv.Atoi(value); err == nil {
		return port
	}
	return 443
}

func shareHostPort(value string) (string, int) {
	if host, port, err := net.SplitHostPort(value); err == nil {
		return host, sharePort(port)
	}
	if index := strings.LastIndex(value, ":"); index > 0 {
		return strings.Trim(value[:index], "[]"), sharePort(value[index+1:])
	}
	return strings.Trim(value, "[]"), 443
}

func queryValue(values url.Values, keys ...string) string {
	for _, key := range keys {
		if value := values.Get(key); value != "" {
			return value
		}
	}
	return ""
}

func shareName(fragment, fallback string) string {
	if decoded, err := url.QueryUnescape(fragment); err == nil && decoded != "" {
		return decoded
	}
	if fallback != "" {
		return fallback
	}
	return "VelaLink 节点"
}

func parseShareLinks(input string) []map[string]any {
	fields := strings.Fields(input)
	if len(fields) == 0 || !strings.Contains(fields[0], "://") {
		return nil
	}
	if proxies, err := convert.ConvertsV2Ray([]byte(strings.Join(fields, "\n"))); err == nil && len(proxies) > 0 {
		return proxies
	}
	nodes := make([]map[string]any, 0)
	for _, rawLine := range fields {
		line := strings.TrimSpace(rawLine)
		lower := strings.ToLower(line)
		switch {
		case strings.HasPrefix(lower, "vmess://"):
			if node := parseVmessLink(line); node != nil {
				nodes = append(nodes, node)
			}
		case strings.HasPrefix(lower, "vless://"):
			if node := parseVlessLink(line); node != nil {
				nodes = append(nodes, node)
			}
		case strings.HasPrefix(lower, "trojan://"):
			if node := parseTrojanLink(line); node != nil {
				nodes = append(nodes, node)
			}
		case strings.HasPrefix(lower, "ss://"):
			if node := parseShadowsocksLink(line); node != nil {
				nodes = append(nodes, node)
			}
		case strings.HasPrefix(lower, "hysteria2://") || strings.HasPrefix(lower, "hy2://"):
			if node := parseHysteria2Link(line); node != nil {
				nodes = append(nodes, node)
			}
		case strings.HasPrefix(lower, "tuic://"):
			if node := parseTuicLink(line); node != nil {
				nodes = append(nodes, node)
			}
		}
	}
	return nodes
}

func parseVmessLink(line string) map[string]any {
	decoded, ok := decodeBase64(strings.TrimPrefix(line, "vmess://"))
	if !ok {
		return nil
	}
	var raw map[string]any
	if json.Unmarshal(decoded, &raw) != nil {
		return nil
	}
	server := shareText(raw["add"])
	if server == "" {
		return nil
	}
	node := map[string]any{
		"name": shareName(shareText(raw["ps"]), server), "type": "vmess", "server": server,
		"port": sharePort(shareText(raw["port"])), "uuid": shareText(raw["id"]),
		"alterId": shareInt(raw["aid"]), "cipher": "auto", "udp": true,
	}
	network := shareText(raw["net"])
	if network != "" {
		node["network"] = network
	}
	if shareText(raw["tls"]) == "tls" {
		node["tls"] = true
	}
	if sni := shareText(raw["sni"]); sni != "" {
		node["servername"] = sni
	}
	if network == "ws" {
		headers := map[string]any{}
		if host := shareText(raw["host"]); host != "" {
			headers["Host"] = host
		}
		node["ws-opts"] = map[string]any{"path": shareText(raw["path"]), "headers": headers}
	}
	if network == "grpc" {
		node["grpc-opts"] = map[string]any{"grpc-service-name": shareText(raw["path"])}
	}
	return node
}

func parseVlessLink(line string) map[string]any {
	parsed, err := url.Parse(line)
	if err != nil || parsed.Hostname() == "" || parsed.User == nil {
		return nil
	}
	query := parsed.Query()
	node := map[string]any{
		"name": shareName(parsed.Fragment, parsed.Hostname()), "type": "vless",
		"server": parsed.Hostname(), "port": sharePort(parsed.Port()),
		"uuid": parsed.User.Username(), "udp": true,
	}
	security := queryValue(query, "security")
	if security == "tls" || security == "reality" {
		node["tls"] = true
	}
	if sni := queryValue(query, "sni", "peer"); sni != "" {
		node["servername"] = sni
	}
	if flow := queryValue(query, "flow"); flow != "" {
		node["flow"] = flow
	}
	if network := queryValue(query, "type"); network != "" {
		node["network"] = network
		if network == "ws" {
			node["ws-opts"] = map[string]any{"path": queryValue(query, "path"), "headers": map[string]any{
				"Host": queryValue(query, "host"),
			}}
		}
		if network == "grpc" {
			node["grpc-opts"] = map[string]any{"grpc-service-name": queryValue(query, "serviceName")}
		}
	}
	if fingerprint := queryValue(query, "fp"); fingerprint != "" {
		node["client-fingerprint"] = fingerprint
	}
	if publicKey := queryValue(query, "pbk"); publicKey != "" {
		node["reality-opts"] = map[string]any{"public-key": publicKey, "short-id": queryValue(query, "sid")}
	}
	return node
}

func parseTrojanLink(line string) map[string]any {
	parsed, err := url.Parse(line)
	if err != nil || parsed.Hostname() == "" || parsed.User == nil {
		return nil
	}
	query := parsed.Query()
	node := map[string]any{
		"name": shareName(parsed.Fragment, parsed.Hostname()), "type": "trojan",
		"server": parsed.Hostname(), "port": sharePort(parsed.Port()),
		"password": parsed.User.Username(), "udp": true,
	}
	if sni := queryValue(query, "sni", "peer"); sni != "" {
		node["sni"] = sni
	}
	if queryValue(query, "allowInsecure", "insecure") == "1" {
		node["skip-cert-verify"] = true
	}
	if network := queryValue(query, "type"); network != "" {
		node["network"] = network
	}
	return node
}

func parseShadowsocksLink(line string) map[string]any {
	body := strings.TrimPrefix(line, "ss://")
	name := ""
	if index := strings.Index(body, "#"); index >= 0 {
		name = body[index+1:]
		body = body[:index]
	}
	credentials := ""
	hostPort := ""
	if index := strings.Index(body, "@"); index >= 0 {
		credentials = body[:index]
		hostPort = body[index+1:]
		if decoded, ok := decodeBase64(credentials); ok {
			credentials = string(decoded)
		}
	} else {
		decoded, ok := decodeBase64(body)
		if !ok {
			return nil
		}
		text := string(decoded)
		index := strings.LastIndex(text, "@")
		if index < 0 {
			return nil
		}
		credentials = text[:index]
		hostPort = text[index+1:]
	}
	parts := strings.SplitN(credentials, ":", 2)
	if len(parts) != 2 {
		return nil
	}
	server, port := shareHostPort(hostPort)
	if server == "" {
		return nil
	}
	return map[string]any{
		"name": shareName(name, server), "type": "ss", "server": server, "port": port,
		"cipher": parts[0], "password": parts[1], "udp": true,
	}
}

func parseHysteria2Link(line string) map[string]any {
	normalized := line
	if strings.HasPrefix(strings.ToLower(line), "hy2://") {
		normalized = "hysteria2://" + line[6:]
	}
	parsed, err := url.Parse(normalized)
	if err != nil || parsed.Hostname() == "" || parsed.User == nil {
		return nil
	}
	query := parsed.Query()
	node := map[string]any{
		"name": shareName(parsed.Fragment, parsed.Hostname()), "type": "hysteria2",
		"server": parsed.Hostname(), "port": sharePort(parsed.Port()),
		"password": parsed.User.Username(), "udp": true,
	}
	if sni := queryValue(query, "sni", "peer"); sni != "" {
		node["sni"] = sni
	}
	if queryValue(query, "insecure") == "1" || queryValue(query, "allowInsecure") == "1" {
		node["skip-cert-verify"] = true
	}
	if obfs := queryValue(query, "obfs"); obfs != "" {
		node["obfs"] = obfs
		node["obfs-password"] = queryValue(query, "obfs-password")
	}
	return node
}

func parseTuicLink(line string) map[string]any {
	parsed, err := url.Parse(line)
	if err != nil || parsed.Hostname() == "" || parsed.User == nil {
		return nil
	}
	query := parsed.Query()
	node := map[string]any{
		"name": shareName(parsed.Fragment, parsed.Hostname()), "type": "tuic",
		"server": parsed.Hostname(), "port": sharePort(parsed.Port()),
		"uuid": parsed.User.Username(), "udp": true,
	}
	if password, ok := parsed.User.Password(); ok {
		node["password"] = password
	}
	if sni := queryValue(query, "sni", "peer"); sni != "" {
		node["sni"] = sni
	}
	if queryValue(query, "allow_insecure", "insecure") == "1" {
		node["skip-cert-verify"] = true
	}
	return node
}

func profile(path string) (parsedProfile, error) {
	return profileWithProviders(path, true)
}

func profileWithProviders(path string, fetchProviders bool) (parsedProfile, error) {
	var result parsedProfile
	file, err := os.Open(path)
	if err != nil {
		return result, errors.New("找不到已导入的配置")
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, maxProfile+1))
	if err != nil || len(data) > maxProfile {
		return result, errors.New("配置无法读取或超过 2 MiB")
	}
	input := strings.TrimSpace(string(data))
	if decoded, ok := decodeSubscription(input); ok {
		input = decoded
	}
	if strings.HasPrefix(strings.ToLower(input), "vela://") {
		payload, _, _ := strings.Cut(input[7:], "?")
		payload, _, _ = strings.Cut(payload, "#")
		payload = strings.NewReplacer("+", "-", "/", "_").Replace(strings.TrimRight(payload, "="))
		decoded, err := base64.RawURLEncoding.DecodeString(payload)
		if err != nil || !json.Valid(decoded) {
			return result, errors.New("vela:// 配置格式无效")
		}
		input = string(decoded)
	}
	var raw any
	var list []any
	if links := parseShareLinks(input); len(links) > 0 {
		list = make([]any, len(links))
		for index, node := range links {
			list[index] = node
		}
	} else {
		if err := yaml.Unmarshal([]byte(input), &raw); err != nil {
			return result, errors.New("无法读取 vela://、JSON、YAML 或分享链接配置")
		}
		switch v := raw.(type) {
		case []any:
			list = v
		case map[string]any:
			result.Raw = v
			if proxies, ok := v["proxies"]; ok {
				list, _ = proxies.([]any)
			} else if _, providers := v["proxy-providers"]; !providers {
				list = []any{v}
			}
			result.Rules, err = parseRules(v["rules"])
			if err != nil {
				return result, err
			}
			result.RuleProviders, _ = v["rule-providers"].(map[string]any)
			result.ProxyProviders, _ = v["proxy-providers"].(map[string]any)
			result.Groups = parseGroups(v["proxy-groups"])
		}
	}
	result.Path = path
	var providerProxies []map[string]any
	if rawConfig, ok := raw.(map[string]any); ok {
		providerProxies, result.ProviderNodes, result.Providers = loadProxyProviders(rawConfig["proxy-providers"], path,
			fetchProviders)
	}
	if len(list) == 0 && len(providerProxies) == 0 {
		return result, errors.New("配置必须包含 1 至 1000 个本地代理节点或代理集合")
	}
	nodes := make([]map[string]any, 0, len(list)+len(providerProxies))
	seen := make(map[string]bool, len(list)+len(providerProxies))
	for _, entry := range list {
		rawNode, _ := entry.(map[string]any)
		node := normalizeNode(rawNode)
		if name, ok := node["name"].(string); ok && !seen[name] {
			seen[name] = true
			nodes = append(nodes, node)
		}
	}
	for _, node := range providerProxies {
		if name, ok := node["name"].(string); ok && !seen[name] {
			seen[name] = true
			nodes = append(nodes, node)
		}
	}
	if len(nodes) == 0 || len(nodes) > 1000 {
		return result, errors.New("配置必须包含 1 至 1000 个可用代理节点")
	}
	result.Proxies = nodes
	return result, nil
}

func providerCachePath(profilePath, kind, name string) string {
	key := sha256.Sum256([]byte(kind + "\x00" + name))
	return filepath.Join(filepath.Dir(profilePath), "core", "provider-cache", filepath.Base(profilePath), fmt.Sprintf("%x", key))
}

func readProviderFile(root, name string) ([]byte, error) {
	if !filepath.IsLocal(name) {
		return nil, errors.New("集合文件路径必须位于配置的资源目录内")
	}
	dir, err := os.OpenRoot(root)
	if err != nil {
		return nil, err
	}
	defer dir.Close()
	file, err := dir.Open(name)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() {
		return nil, errors.New("集合资源必须是普通文件")
	}
	data, err := io.ReadAll(io.LimitReader(file, maxProfile+1))
	if len(data) > maxProfile {
		return nil, errors.New("集合文件超过 2 MiB")
	}
	return data, err
}

func providerFiles(profilePath string) string {
	return filepath.Join(filepath.Dir(profilePath), "provider-files", filepath.Base(profilePath))
}

func writeProviderCache(path string, data []byte) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	file, err := os.CreateTemp(dir, ".provider-*")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	_, writeErr := file.Write(data)
	if err := errors.Join(writeErr, file.Close()); err != nil {
		return err
	}
	return os.Rename(file.Name(), path)
}

func parseProviderProxies(data []byte) []map[string]any {
	if proxies, err := convert.ConvertsV2Ray(data); err == nil && len(proxies) > 0 {
		return proxies
	}
	var raw any
	if yaml.Unmarshal(data, &raw) != nil {
		return nil
	}
	var list []any
	switch value := raw.(type) {
	case []any:
		list = value
	case map[string]any:
		list, _ = value["proxies"].([]any)
	}
	nodes := make([]map[string]any, 0, len(list))
	for _, entry := range list {
		if node, ok := entry.(map[string]any); ok {
			nodes = append(nodes, normalizeNode(node))
		}
	}
	return nodes
}

func loadProxyProviders(raw any, profilePath string, fetch bool) ([]map[string]any, map[string][]string, []providerInfo) {
	providers, _ := raw.(map[string]any)
	if len(providers) == 0 {
		return nil, nil, nil
	}
	all := make([]map[string]any, 0)
	names := make(map[string][]string, len(providers))
	infos := make([]providerInfo, 0, len(providers))
	for name, entry := range providers {
		def, _ := entry.(map[string]any)
		if def == nil {
			continue
		}
		var data []byte
		var nodes []map[string]any
		var cacheToWrite string
		inline := first(def["payload"], def["proxies"])
		if inline != nil && (def["type"] == "inline" || def["proxies"] != nil) {
			if encoded, err := yaml.Marshal(map[string]any{"proxies": inline}); err == nil {
				data = encoded
			}
		} else {
			kind, _ := def["type"].(string)
			switch kind {
			case "file":
				filePath, _ := def["path"].(string)
				data, _ = readProviderFile(providerFiles(profilePath), filePath)
			case "http":
				cachePath := providerCachePath(profilePath, "proxy", name)
				data, _ = readProviderFile(filepath.Dir(cachePath), filepath.Base(cachePath))
				nodes = parseProviderProxies(data)
				if len(nodes) == 0 && fetch {
					data, _ = downloadProvider(def)
					cacheToWrite = cachePath
				}
			}
		}
		if len(nodes) == 0 {
			nodes = parseProviderProxies(data)
		}
		if len(nodes) == 0 {
			continue
		}
		providerNames := make([]string, 0, len(nodes))
		for _, node := range nodes {
			if nodeName, ok := node["name"].(string); ok && nodeName != "" {
				providerNames = append(providerNames, nodeName)
				all = append(all, node)
			}
		}
		if len(providerNames) == 0 {
			continue
		}
		if cacheToWrite != "" {
			_ = writeProviderCache(cacheToWrite, data)
		}
		names[name] = providerNames
		infos = append(infos, providerInfo{Name: name, Count: len(providerNames), UpdatedAt: time.Now().UnixMilli()})
	}
	return all, names, infos
}

func downloadProvider(def map[string]any) ([]byte, error) {
	address, _ := def["url"].(string)
	if address == "" {
		return nil, errors.New("代理集合缺少地址")
	}
	request, err := http.NewRequest(http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	if headers, ok := def["header"].(map[string]any); ok {
		for key, value := range headers {
			if text, ok := value.(string); ok {
				request.Header.Set(key, text)
			}
		}
	}
	client := &http.Client{Timeout: 10 * time.Second}
	response, err := client.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, errors.New("代理集合下载失败")
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, maxProfile+1))
	if err != nil || len(data) > maxProfile {
		return nil, errors.New("代理集合超过 2 MiB")
	}
	return data, nil
}

func expandGroups(groups []map[string]any, providerNodes map[string][]string) {
	for _, group := range groups {
		use, _ := group["use"].([]any)
		if len(use) == 0 {
			continue
		}
		members := groupMembers(group["proxies"])
		seen := make(map[string]bool, len(members))
		for _, member := range members {
			seen[member] = true
		}
		for _, entry := range use {
			provider, ok := entry.(string)
			if !ok {
				continue
			}
			for _, member := range providerNodes[provider] {
				if !seen[member] {
					seen[member] = true
					members = append(members, member)
				}
			}
		}
		group["proxies"] = members
		delete(group, "use")
	}
}

func parseRules(raw any) ([]string, error) {
	if raw == nil {
		return nil, nil
	}
	list, ok := raw.([]any)
	if !ok {
		return nil, errors.New("分流规则必须为列表")
	}
	rules := make([]string, 0, len(list))
	for index, entry := range list {
		rule, ok := entry.(string)
		if !ok || strings.TrimSpace(rule) == "" {
			return nil, fmt.Errorf("第 %d 条分流规则格式无效", index+1)
		}
		rules = append(rules, strings.TrimSpace(rule))
	}
	return rules, nil
}

func parseGroups(raw any) []map[string]any {
	list, _ := raw.([]any)
	groups := make([]map[string]any, 0, len(list))
	for _, entry := range list {
		if group, ok := entry.(map[string]any); ok {
			copy := make(map[string]any, len(group))
			for key, value := range group {
				copy[key] = value
			}
			groups = append(groups, copy)
		}
	}
	return groups
}

func describeGroups(parsed parsedProfile, proxies []map[string]any) []groupInfo {
	groups := parseGroups(parsed.Raw["proxy-groups"])
	expandGroups(groups, parsed.ProviderNodes)
	groups = usableGroups(groups, proxies, nil)
	result := make([]groupInfo, 0, len(groups))
	for _, group := range groups {
		result = append(result, groupInfo{Name: group["name"].(string), Type: group["type"].(string),
			Members: group["proxies"].([]string)})
	}
	return result
}

func groupMembers(raw any) []string {
	if members, ok := raw.([]string); ok {
		return members
	}
	list, _ := raw.([]any)
	members := make([]string, 0, len(list))
	for _, entry := range list {
		if name, ok := entry.(string); ok {
			members = append(members, name)
		}
	}
	return members
}

func normalizeNode(raw map[string]any) map[string]any {
	if raw == nil {
		return nil
	}
	legacy := raw["host"] != nil || raw["protocol"] != nil || raw["type"] == nil ||
		raw["publicKey"] != nil || raw["public-key"] != nil || raw["pbk"] != nil
	raw["server"] = first(raw["server"], raw["host"])
	raw["type"] = first(raw["type"], raw["protocol"], "vless")
	raw["port"] = first(raw["port"], 443)
	raw["udp"] = first(raw["udp"], true)
	raw["name"] = first(raw["name"], "VelaLink 节点")
	if servername := first(raw["sni"], raw["servername"]); servername != nil {
		raw["servername"] = servername
	}
	if raw["type"] == "vless" && legacy {
		raw["flow"] = first(raw["flow"], "xtls-rprx-vision")
		raw["client-fingerprint"] = first(raw["client-fingerprint"], raw["fingerprint"], raw["fp"], "chrome")
		raw["packet-encoding"] = first(raw["packet-encoding"], "xudp")
		raw["tls"] = first(raw["tls"], true)
		raw["reality-opts"] = first(raw["reality-opts"], map[string]any{
			"public-key": first(raw["publicKey"], raw["public-key"], raw["pbk"]),
			"short-id":   first(raw["shortId"], raw["short-id"], raw["sid"], ""),
		})
	}
	return raw
}

func first(values ...any) any {
	for _, value := range values {
		if value != nil {
			return value
		}
	}
	return nil
}

func usable(nodes []map[string]any, ipv6 bool) ([]map[string]any, int) {
	valid := make([]map[string]any, 0, len(nodes))
	seen := make(map[string]bool)
	for _, node := range nodes {
		name, ok := node["name"].(string)
		if !ok || strings.TrimSpace(name) == "" || len(name) > 256 || seen[name] {
			continue
		}
		server, ok := node["server"].(string)
		if !ok || strings.TrimSpace(server) == "" {
			continue
		}
		node["server"] = strings.Trim(server, "[]")
		if ipv6 {
			if addr, err := netip.ParseAddr(node["server"].(string)); err == nil && addr.Unmap().Is4() {
				continue
			}
			node["ip-version"] = "ipv6"
		}
		parsed, err := adapter.ParseProxy(node)
		if err != nil {
			continue
		}
		_ = parsed.Close()
		seen[name] = true
		valid = append(valid, node)
	}
	return valid, len(nodes) - len(valid)
}

//export VelaInspect
func VelaInspect(path *C.char, family C.int) *C.char {
	parsed, err := profile(C.GoString(path))
	if err != nil {
		return respond(reply{Error: err.Error()})
	}
	nodes, skipped := usable(parsed.Proxies, family != 0)
	names := make([]string, 0, len(nodes))
	types := make(map[string]string, len(nodes))
	for _, node := range nodes {
		name := node["name"].(string)
		names = append(names, name)
		types[name], _ = node["type"].(string)
	}
	if len(names) == 0 {
		return respond(reply{Error: "没有符合当前模式的可用节点，请检查协议、入口地址和节点参数"})
	}
	return respond(reply{Nodes: names, NodeTypes: types, Skipped: skipped, Groups: describeGroups(parsed, nodes),
		Providers: parsed.Providers, RuleCount: len(parsed.Rules)})
}

func safetyRules(policy int, dns []string) []string {
	rules := []string{
		"DOMAIN,localhost,DIRECT", "DOMAIN-SUFFIX,local,DIRECT", "DOMAIN-SUFFIX,lan,DIRECT",
		"IP-CIDR,127.0.0.0/8,DIRECT,no-resolve", "IP-CIDR,169.254.0.0/16,DIRECT,no-resolve",
		"IP-CIDR,10.0.0.0/8,DIRECT,no-resolve", "IP-CIDR,224.0.0.0/4,DIRECT,no-resolve",
		"IP-CIDR,172.16.0.0/12,DIRECT,no-resolve", "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
		"IP-CIDR6,::1/128,DIRECT,no-resolve", "IP-CIDR6,fc00::/7,DIRECT,no-resolve", "IP-CIDR6,fe80::/10,DIRECT,no-resolve",
	}
	if policy == 3 {
		rules = append(rules, "IP-CIDR6,::/0,DIRECT,no-resolve")
		for _, address := range dns {
			if ip, err := netip.ParseAddr(address); err == nil && ip.Is4() {
				rules = append(rules, "IP-CIDR,"+netip.PrefixFrom(ip, 32).String()+",DIRECT,no-resolve")
			}
		}
	}
	return rules
}

func usableGroups(raw []map[string]any, proxies []map[string]any, providers map[string]any) []map[string]any {
	proxyNames := make(map[string]bool, len(proxies))
	for _, builtin := range []string{"DIRECT", "REJECT", "REJECT-DROP", "PASS", "PASS-RULE", "COMPATIBLE"} {
		proxyNames[builtin] = true
	}
	for _, proxy := range proxies {
		if name, ok := proxy["name"].(string); ok {
			proxyNames[name] = true
		}
	}
	kept := make(map[string]bool, len(raw))
	usesProviders := make(map[string][]string, len(raw))
	for _, group := range raw {
		name, _ := group["name"].(string)
		for _, use := range groupMembers(group["use"]) {
			if _, exists := providers[use]; exists {
				usesProviders[name] = append(usesProviders[name], use)
			}
		}
		if len(usesProviders[name]) > 0 ||
			(len(providers) > 0 && (group["include-all"] == true || group["include-all-providers"] == true)) ||
			(len(proxies) > 0 && (group["include-all"] == true || group["include-all-proxies"] == true)) {
			kept[name] = true
		}
	}
	for changed := true; changed; {
		changed = false
		for _, group := range raw {
			name, _ := group["name"].(string)
			if name == "" || kept[name] {
				continue
			}
			for _, member := range groupMembers(group["proxies"]) {
				if proxyNames[member] || kept[member] {
					kept[name] = true
					changed = true
					break
				}
			}
		}
	}
	result := make([]map[string]any, 0, len(raw))
	for _, group := range raw {
		name, _ := group["name"].(string)
		kind, _ := group["type"].(string)
		if name == "" || kind == "" || !kept[name] {
			continue
		}
		members := make([]string, 0)
		for _, member := range groupMembers(group["proxies"]) {
			if proxyNames[member] || kept[member] {
				members = append(members, member)
			}
		}
		copy := make(map[string]any, len(group))
		for key, value := range group {
			copy[key] = value
		}
		copy["proxies"] = members
		delete(copy, "use")
		if use := usesProviders[name]; len(use) > 0 {
			copy["use"] = use
		}
		result = append(result, copy)
	}
	return result
}

func matchTarget(rules []string) (string, bool) {
	for _, rule := range rules {
		if kind, _, target, _ := rulecommon.ParseRulePayload(rule, true); kind == "MATCH" {
			return target, true
		}
	}
	return "", false
}

func ruleProvidersConfig(parsed parsedProfile) (map[string]any, error) {
	providers := make(map[string]any)
	for name, entry := range parsed.RuleProviders {
		def, _ := entry.(map[string]any)
		if def == nil || name == "" {
			return nil, errors.New("规则集合定义无效")
		}
		config := make(map[string]any, len(def))
		for key, value := range def {
			config[key] = value
		}
		delete(config, "path-in-bundle")
		cachePath := providerCachePath(parsed.Path, "rule", name)
		kind, _ := def["type"].(string)
		switch kind {
		case "http":
			config["path"] = cachePath
		case "inline":
		case "file":
			filePath, _ := def["path"].(string)
			data, err := readProviderFile(providerFiles(parsed.Path), filePath)
			if err != nil {
				return nil, fmt.Errorf("规则集合 %q 的本地文件不可读", name)
			}
			if err := writeProviderCache(cachePath, data); err != nil {
				return nil, fmt.Errorf("规则集合 %q 无法写入缓存", name)
			}
			config["path"] = cachePath
		default:
			return nil, fmt.Errorf("规则集合 %q 的类型不受支持", name)
		}
		providers[name] = config
	}
	return providers, nil
}

func proxyProvidersConfig(parsed parsedProfile) (map[string]any, error) {
	providers := make(map[string]any, len(parsed.ProxyProviders))
	for name, entry := range parsed.ProxyProviders {
		def, _ := entry.(map[string]any)
		if def == nil || name == "" {
			return nil, errors.New("代理集合定义无效")
		}
		config := make(map[string]any, len(def))
		for key, value := range def {
			config[key] = value
		}
		cachePath := providerCachePath(parsed.Path, "proxy", name)
		kind, _ := config["type"].(string)
		if inline := def["proxies"]; inline != nil {
			kind = "inline"
			config["type"] = kind
			config["payload"] = inline
		}
		switch kind {
		case "http":
			config["path"] = cachePath
			if size := shareInt(config["size-limit"]); size <= 0 || size > maxProfile {
				config["size-limit"] = maxProfile
			}
		case "file":
			filePath, _ := def["path"].(string)
			data, err := readProviderFile(providerFiles(parsed.Path), filePath)
			if err != nil {
				return nil, fmt.Errorf("代理集合 %q 的本地文件不可读", name)
			}
			if err := writeProviderCache(cachePath, data); err != nil {
				return nil, fmt.Errorf("代理集合 %q 无法写入缓存", name)
			}
			config["path"] = cachePath
		case "inline":
			delete(config, "path")
		default:
			return nil, fmt.Errorf("代理集合 %q 的类型不受支持", name)
		}
		providers[name] = config
	}
	return providers, nil
}

func settingsProfile(parsed parsedProfile, selected string, fd int, policy int, opts options) ([]byte, error) {
	dns := opts.DNS
	for _, address := range dns {
		if _, err := netip.ParseAddr(address); err != nil {
			return nil, errors.New("系统 DNS 地址无效")
		}
	}
	if len(dns) == 0 {
		return nil, errors.New("系统网络没有可用的 DNS")
	}
	proxies, _ := usable(parsed.Proxies, false)
	providers, err := proxyProvidersConfig(parsed)
	if err != nil {
		return nil, err
	}
	groups := usableGroups(parsed.Groups, proxies, providers)
	if len(parsed.Groups) > 0 && len(groups) == 0 {
		return nil, errors.New("配置中没有可用的代理组")
	}
	target := ""
	for _, group := range groups {
		if kind, _ := group["type"].(string); kind == "select" {
			target, _ = group["name"].(string)
			break
		}
	}
	if target == "" && len(groups) > 0 {
		target, _ = groups[0]["name"].(string)
	}
	rules := safetyRules(policy, dns)
	for _, proxy := range proxies {
		if target == "" && proxy["name"] == selected {
			target = selected
		}
		if host, ok := proxy["server"].(string); ok {
			if address, err := netip.ParseAddr(host); err == nil && len(rules) < 160 {
				kind := "IP-CIDR"
				if address.Is6() {
					kind = "IP-CIDR6"
				}
				rules = append(rules, kind+","+netip.PrefixFrom(address, address.BitLen()).String()+",DIRECT,no-resolve")
			}
		}
	}
	if target == "" {
		return nil, errors.New("所选节点已不存在或不兼容")
	}
	if policy == 0 {
		rules = append(rules, parsed.Rules...)
	}
	if configured, ok := matchTarget(rules); !ok {
		rules = append(rules, "MATCH,"+target)
	} else {
		switch configured {
		case "", "REJECT", "REJECT-DROP", "PASS", "PASS-RULE", "COMPATIBLE":
		default:
			target = configured
		}
	}

	config := map[string]any{
		"mode": "rule", "ipv6": true, "log-level": resolveLogLevel(opts.LogLevel),
		"find-process-mode": "off", "geo-auto-update": false,
		"proxies":         proxies,
		"proxy-groups":    groups,
		"proxy-providers": providers,
		"rules":           rules,
		"profile":         map[string]any{"store-selected": false, "store-fake-ip": true},
	}
	if policy == 0 {
		providers, err := ruleProvidersConfig(parsed)
		if err != nil {
			return nil, err
		}
		if len(providers) > 0 {
			config["rule-providers"] = providers
		}
		if subRules, ok := parsed.Raw["sub-rules"]; ok {
			config["sub-rules"] = subRules
		}
	}
	tun := map[string]any{
		"enable": true, "device": "vpn-tun", "stack": resolveTunStack(opts.TunStack),
		"mtu": opts.MTU, "auto-route": false, "auto-detect-interface": false,
		"file-descriptor": fd, "inet4-address": []string{"198.18.0.1/30"},
		"inet6-address": []string{"fd7a:115c:a1e0::1/126"},
		"dns-hijack":    []string{"any:53", "tcp://any:53"},
	}
	config["tun"] = tun
	dnsSettings, err := dnsConfig(opts, policy, target, dns)
	if err != nil {
		return nil, err
	}
	config["dns"] = dnsSettings
	if opts.Sniffer {
		config["sniffer"] = snifferConfig(true)
	}
	if opts.ProfileNetwork {
		applyProfileNetwork(config, parsed.Raw)
	}
	return json.Marshal(config)
}

func applyProfileNetwork(config, source map[string]any) {
	for _, key := range []string{"hosts", "ntp", "sniffer", "unified-delay", "tcp-concurrent", "keep-alive-idle", "keep-alive-interval", "disable-keep-alive"} {
		if value, ok := source[key]; ok {
			config[key] = value
		}
	}
	if dns, ok := source["dns"].(map[string]any); ok {
		effective := config["dns"].(map[string]any)
		for key, value := range dns {
			switch key {
			case "enable", "listen", "ipv6":
				// The platform owns the resolver lifecycle, listener and address families.
			default:
				effective[key] = value
			}
		}
	}
}

func settings(node map[string]any, fd int, policy int, opts options) ([]byte, error) {
	dns := opts.DNS
	for _, address := range dns {
		if _, err := netip.ParseAddr(address); err != nil {
			return nil, errors.New("系统 DNS 地址无效")
		}
	}
	if len(dns) == 0 && policy != 3 {
		return nil, errors.New("系统网络没有可用的 DNS")
	}
	target := outbound
	if policy == 2 {
		target = "DIRECT"
	}
	rules := []string{}
	rules = append(rules, "DOMAIN,localhost,DIRECT", "DOMAIN-SUFFIX,local,DIRECT", "DOMAIN-SUFFIX,lan,DIRECT",
		"IP-CIDR,127.0.0.0/8,DIRECT,no-resolve", "IP-CIDR,169.254.0.0/16,DIRECT,no-resolve",
		"IP-CIDR,10.0.0.0/8,DIRECT,no-resolve", "IP-CIDR,224.0.0.0/4,DIRECT,no-resolve",
		"IP-CIDR,172.16.0.0/12,DIRECT,no-resolve", "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
		"IP-CIDR6,::1/128,DIRECT,no-resolve", "IP-CIDR6,fc00::/7,DIRECT,no-resolve", "IP-CIDR6,fe80::/10,DIRECT,no-resolve")
	if policy == 3 {
		rules = append(rules, "IP-CIDR6,::/0,DIRECT,no-resolve")
		for _, address := range dns {
			if ip, err := netip.ParseAddr(address); err == nil && ip.Is4() {
				rules = append(rules, "IP-CIDR,"+netip.PrefixFrom(ip, 32).String()+",DIRECT,no-resolve")
			}
		}
	}
	proxies := []map[string]any{}
	if node != nil {
		proxies = append(proxies, node)
		if host, ok := node["server"].(string); ok {
			if address, err := netip.ParseAddr(host); err == nil {
				kind := "IP-CIDR"
				if address.Is6() {
					kind = "IP-CIDR6"
				}
				rules = append(rules, kind+","+netip.PrefixFrom(address, address.BitLen()).String()+",DIRECT,no-resolve")
			}
		}
	}
	rules = append(rules, "MATCH,"+target)
	if target != "DIRECT" {
		rules = append(rules, "MATCH,REJECT")
	}

	config := map[string]any{
		"mode": "rule", "ipv6": true, "log-level": resolveLogLevel(opts.LogLevel),
		"find-process-mode": "off", "geo-auto-update": false,
		"proxies": proxies,
		"rules":   rules,
		"profile": map[string]any{"store-selected": true, "store-fake-ip": true},
	}
	tun := map[string]any{
		"enable": true, "device": "vpn-tun", "stack": resolveTunStack(opts.TunStack),
		"mtu": opts.MTU, "auto-route": false, "auto-detect-interface": false,
		"file-descriptor": fd, "inet4-address": []string{"198.18.0.1/30"},
	}
	if policy != 3 {
		tun["inet6-address"] = []string{"fd7a:115c:a1e0::1/126"}
		tun["dns-hijack"] = []string{"any:53", "tcp://any:53"}
		dnsSettings, err := dnsConfig(opts, policy, target, dns)
		if err != nil {
			return nil, err
		}
		config["dns"] = dnsSettings
		if opts.Sniffer {
			config["sniffer"] = snifferConfig(true)
		}
	}
	config["tun"] = tun
	return json.Marshal(config)
}

func configBytes(path, name string, fd, policy int, opts options) ([]byte, error) {
	if policy == 2 {
		return settings(nil, fd, policy, opts)
	}
	parsed, err := profile(path)
	if err != nil {
		return nil, err
	}
	return configProfileBytes(parsed, name, fd, policy, opts)
}

func configProfileBytes(parsed parsedProfile, name string, fd, policy int, opts options) ([]byte, error) {
	if policy == 0 && parsed.Path != "" {
		overrides, err := readDomainOverrides(parsed.Path + ".rules")
		if err != nil {
			return nil, err
		}
		parsed.Rules = append(overrides, parsed.Rules...)
	}
	if (len(parsed.Groups) > 0 && policy != 3) || (policy == 0 && len(parsed.Rules) > 0) ||
		(opts.ProfileNetwork && policy < 2) {
		return settingsProfile(parsed, name, fd, policy, opts)
	}
	for _, node := range parsed.Proxies {
		if label, _ := node["name"].(string); label == name {
			valid, _ := usable([]map[string]any{node}, policy == 3)
			if len(valid) == 0 {
				break
			}
			node["name"] = outbound
			return settings(node, fd, policy, opts)
		}
	}
	return nil, errors.New("所选节点已不存在或不兼容")
}

func readDomainOverrides(path string) ([]string, error) {
	file, err := os.Open(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, errors.New("无法读取域名覆写")
	}
	defer file.Close()
	const limit = 32 * 1024
	data, err := io.ReadAll(io.LimitReader(file, limit+1))
	if err != nil || len(data) > limit {
		return nil, errors.New("域名覆写无法读取或过大")
	}
	return parseOverrides(string(data), nil)
}

func parseOverrides(text string, parsed *parsedProfile) ([]string, error) {
	if len(text) > 32*1024 {
		return nil, errors.New("规则覆写超过 32 KiB")
	}
	targets := map[string]bool{"DIRECT": true, "REJECT": true, "REJECT-DROP": true, "PASS-RULE": true}
	if parsed != nil {
		nodes, _ := usable(parsed.Proxies, false)
		for _, node := range nodes {
			targets[node["name"].(string)] = true
		}
		for _, group := range usableGroups(parsed.Groups, nodes, parsed.ProxyProviders) {
			targets[group["name"].(string)] = true
		}
	}
	var rules []string
	for index, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if len(rules) >= 100 {
			return nil, errors.New("最多保存 100 条覆写规则")
		}
		parts := strings.Split(line, ",")
		for i := range parts {
			parts[i] = strings.TrimSpace(parts[i])
		}
		if len(parts) < 3 || len(parts) > 4 || parts[2] == "" || (len(parts) == 4 && parts[3] != "no-resolve") {
			return nil, fmt.Errorf("第 %d 行覆写规则格式无效", index+1)
		}
		kind, payload, target := strings.ToUpper(parts[0]), parts[1], parts[2]
		switch kind {
		case "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "DOMAIN-WILDCARD", "IP-CIDR", "IP-CIDR6",
			"SRC-IP-CIDR", "DST-PORT", "SRC-PORT", "NETWORK", "RULE-SET":
		default:
			return nil, fmt.Errorf("第 %d 行使用了不支持的覆写类型 %q", index+1, kind)
		}
		if parsed != nil && !targets[target] {
			return nil, fmt.Errorf("第 %d 行找不到出站 %q", index+1, target)
		}
		if kind == "RULE-SET" && parsed != nil && parsed.RuleProviders[payload] == nil {
			return nil, fmt.Errorf("第 %d 行找不到规则集合 %q", index+1, payload)
		}
		if _, err := mihomorules.ParseRule(kind, payload, target, parts[3:], nil); err != nil {
			return nil, fmt.Errorf("第 %d 行覆写规则无效：%w", index+1, err)
		}
		parts[0] = kind
		rules = append(rules, strings.Join(parts, ","))
	}
	return rules, nil
}

func start(path, name, home string, fd, policy int, opts options) error {
	if service.listener != nil {
		return errors.New("隧道已启动")
	}
	if fd <= 0 || policy < 0 || policy > 3 || opts.MTU < 1280 || opts.MTU > 1500 || opts.NetID <= 0 {
		return errors.New("隧道参数无效")
	}
	data, err := configBytes(path, name, fd, policy, opts)
	if err != nil {
		return err
	}

	constant.SetHomeDir(home)
	startLog(home)
	underlay.Store(opts.NetID)
	cfg, err := executor.ParseWithBytes(data)
	if err != nil {
		logState.Lock()
		if logState.file != nil {
			appendLog("ERROR", fmt.Sprintf("Configuration rejected by mihomo: %v", err))
		}
		logState.Unlock()
		stopLog()
		underlay.Store(0)
		return errors.New("mihomo 无法加载配置，请检查节点、代理组和分流规则，或查看运行日志")
	}
	tun := cfg.General.Tun
	cfg.General.Tun.Enable = false
	if opts.MixedPort >= 1024 && opts.MixedPort <= 65535 {
		cfg.General.MixedPort = opts.MixedPort
		cfg.General.AllowLan = false
	}
	statistic.DefaultManager.ResetStatistic()
	executor.ApplyConfig(cfg, true)
	applyGroupSelections(policy, opts.Selections)
	listener, err := sing_tun.New(tun, tunnel.Tunnel)
	if err != nil && tun.Stack != constant.TunGvisor {
		opts.TunStack = "gvisor"
		tun.Stack = constant.TunGvisor
		listener, err = sing_tun.New(tun, tunnel.Tunnel)
	}
	if err != nil {
		proxyListener.ReCreateMixed(0, tunnel.Tunnel)
		executor.Shutdown()
		underlay.Store(0)
		stopLog()
		return fmt.Errorf("mihomo 无法启动系统 TUN：%w", err)
	}
	service.listener = listener
	service.fd, service.policy, service.options = fd, policy, opts
	service.path = path
	return nil
}

//export VelaStart
func VelaStart(path, name, home *C.char, fd, policy C.int, dnsJSON *C.char) *C.char {
	service.Lock()
	defer service.Unlock()
	var opts options
	if err := json.Unmarshal([]byte(C.GoString(dnsJSON)), &opts); err != nil {
		return respond(reply{Error: "网络参数无效"})
	}
	if err := start(C.GoString(path), C.GoString(name), C.GoString(home), int(fd), int(policy), opts); err != nil {
		return respond(reply{Error: err.Error()})
	}
	return respond(reply{MixedPort: proxyListener.GetPorts().MixedPort})
}

//export VelaSwitch
func VelaSwitch(path, name *C.char) *C.char {
	service.Lock()
	defer service.Unlock()
	if service.listener == nil || service.policy == 2 {
		return respond(reply{Error: "当前没有可切换的代理隧道"})
	}
	targetPath, target := C.GoString(path), C.GoString(name)
	parsed, err := profile(targetPath)
	if err != nil {
		return respond(reply{Error: err.Error()})
	}
	if len(parsed.Groups) > 0 && service.policy != 3 {
		if targetPath != service.path {
			return respond(reply{Error: "请断开 VPN 后切换到此代理组配置"})
		}
		proxies := tunnel.Proxies()
		proxy := defaultOutboundProxy(tunnel.Rules(), proxies)
		if proxy == nil || proxy.Adapter().Type() != constant.Selector {
			return respond(reply{Error: "当前默认出站由订阅规则控制，请在代理组中选择线路"})
		}
		if err := setGroup(proxies, proxy.Name(), target); err != nil {
			return respond(reply{Error: err.Error()})
		}
		VelaClose(nil)
		return respond(reply{SelectedGroup: proxy.Name()})
	}
	data, err := configProfileBytes(parsed, target, service.fd, service.policy, service.options)
	if err != nil {
		return respond(reply{Error: err.Error()})
	}
	cfg, err := executor.ParseWithBytes(data)
	if err != nil {
		return respond(reply{Error: "候选节点无法加载，已保留原线路"})
	}
	if service.policy == 0 && len(parsed.Rules) > 0 {
		if proxy := defaultOutboundProxy(cfg.Rules, cfg.Proxies); proxy == nil || proxy.Name() != target {
			return respond(reply{Error: "当前默认出站由订阅规则控制，无法切换到该节点"})
		}
	}
	cfg.General.Tun.Enable = false
	executor.ApplyConfig(cfg, false)
	service.path = targetPath
	VelaClose(nil)
	return respond(reply{})
}

func setGroup(proxies map[string]constant.Proxy, name, member string) error {
	proxy := proxies[name]
	if proxy == nil {
		return errors.New("代理组不存在")
	}
	selector, ok := proxy.Adapter().(outboundgroup.SelectAble)
	if !ok {
		return errors.New("该代理不支持手动选择")
	}
	if err := selector.Set(member); err != nil {
		return errors.New("该成员不在当前代理组中")
	}
	return nil
}

func applyGroupSelections(policy int, selections map[string]string) {
	if policy >= 2 {
		return
	}
	proxies := tunnel.Proxies()
	for group, member := range selections {
		if err := setGroup(proxies, group, member); err != nil {
			mihomolog.Warnln("Group selection for %q could not be restored: %v", group, err)
		}
	}
}

//export VelaSelectGroup
func VelaSelectGroup(path, group, member *C.char) *C.char {
	service.Lock()
	defer service.Unlock()
	if service.listener == nil || service.policy >= 2 || service.path != C.GoString(path) {
		return respond(reply{Error: "当前没有可切换的代理隧道"})
	}
	proxies := tunnel.Proxies()
	name, selected := C.GoString(group), C.GoString(member)
	if err := setGroup(proxies, name, selected); err != nil {
		return respond(reply{Error: err.Error()})
	}
	VelaClose(nil)
	if proxy := defaultOutboundProxy(tunnel.Rules(), proxies); proxy != nil && proxy.Name() == name {
		return respond(reply{Node: selected})
	}
	return respond(reply{})
}

//export VelaClose
func VelaClose(id *C.char) {
	if id != nil && C.GoString(id) != "" {
		if connection := statistic.DefaultManager.Get(C.GoString(id)); connection != nil {
			_ = connection.Close()
		}
		return
	}
	statistic.DefaultManager.Range(func(connection statistic.Tracker) bool {
		_ = connection.Close()
		return true
	})
}

//export VelaProbe
func VelaProbe(path, query *C.char, family C.int) *C.char {
	ipv6 := family != 0
	probe := C.GoString(query)
	if C.GoString(path) == "" {
		if probe == "active" {
			return respond(verifyOutbound())
		}
		client := &http.Client{Timeout: 5 * time.Second, Transport: &http.Transport{}}
		started := time.Now()
		response, err := client.Get("https://ipv6.icanhazip.com/")
		if err != nil {
			return respond(reply{Error: "原生 IPv6 检测未通过"})
		}
		defer response.Body.Close()
		if response.StatusCode != 200 {
			return respond(reply{Error: "原生 IPv6 检测未通过"})
		}
		return respond(reply{Delays: map[string]int{"ipv6": int(time.Since(started).Milliseconds())}})
	}
	kind := ""
	for _, prefix := range []string{"ipv4:", "ipv6:", "entry:"} {
		if strings.HasPrefix(probe, prefix) {
			kind = strings.TrimSuffix(prefix, ":")
			probe = strings.TrimPrefix(probe, prefix)
			break
		}
	}
	var names []string
	if json.Unmarshal([]byte(probe), &names) != nil || len(names) == 0 || len(names) > 24 {
		return respond(reply{Error: "每批可检测 1 至 24 个节点"})
	}
	return respond(probeNodes(C.GoString(path), names, kind, ipv6))
}

const (
	probeTimeout          = -1
	probeUnavailable      = -2
	probeConnectionFailed = -3
	probeUnexpectedStatus = -4
)

type probeTunnel struct {
	constant.Tunnel
	proxies map[string]constant.Proxy
}

func (t *probeTunnel) Proxies() map[string]constant.Proxy {
	return t.proxies
}

func liveProbeProxies(path string) map[string]constant.Proxy {
	proxies := make(map[string]constant.Proxy)
	service.Lock()
	defer service.Unlock()
	if service.listener == nil || service.path != path || service.policy >= 2 {
		return proxies
	}
	for name, proxy := range tunnel.Proxies() {
		proxies[name] = proxy
	}
	for _, provider := range tunnel.Providers() {
		for _, proxy := range provider.Proxies() {
			if proxies[proxy.Name()] == nil {
				proxies[proxy.Name()] = proxy
			}
		}
	}
	return proxies
}

func localProbeGraph(parsed parsedProfile, ipv6 bool) (map[string]constant.Proxy, func(), error) {
	nodes, _ := usable(parsed.Proxies, ipv6)
	byName := make(map[string]map[string]any, len(nodes))
	for _, node := range nodes {
		byName[node["name"].(string)] = node
	}
	providerConfigs := make(map[string]map[string]any, len(parsed.ProviderNodes))
	groupProviders := make(map[string]any, len(parsed.ProviderNodes))
	for name, members := range parsed.ProviderNodes {
		payload := make([]map[string]any, 0, len(members))
		for _, member := range members {
			if node := byName[member]; node != nil {
				payload = append(payload, node)
			}
		}
		if len(payload) > 0 {
			providerConfigs[name] = map[string]any{"type": "inline", "payload": payload}
			groupProviders[name] = providerConfigs[name]
		}
	}
	scope := &probeTunnel{Tunnel: tunnel.Tunnel}
	graph, providers, err := config.ParseProxyGraph(&config.RawConfig{
		Proxy: nodes, ProxyGroup: usableGroups(parsed.Groups, nodes, groupProviders), ProxyProvider: providerConfigs,
	}, scope)
	if err != nil {
		return nil, nil, err
	}
	scope.proxies = graph
	closeGraph := func() {
		for _, provider := range providers {
			if closer, ok := provider.(io.Closer); ok {
				_ = closer.Close()
			}
		}
		for _, proxy := range graph {
			_ = proxy.Close()
		}
	}
	return graph, closeGraph, nil
}

func probeNodes(path string, names []string, kind string, ipv6 bool) reply {
	proxies := liveProbeProxies(path)
	servers := make(map[string]string)
	if kind == "entry" || slices.ContainsFunc(names, func(name string) bool { return proxies[name] == nil }) {
		parsed, err := profile(path)
		if err != nil {
			return reply{Error: err.Error()}
		}
		if kind == "entry" {
			for _, node := range parsed.Proxies {
				name, _ := node["name"].(string)
				server, _ := node["server"].(string)
				servers[name] = strings.Trim(server, "[]")
			}
		} else {
			local, closeGraph, err := localProbeGraph(parsed, ipv6)
			if err != nil {
				mihomolog.Warnln("Could not prepare the node probe graph: %v", err)
				return reply{Error: "无法加载测速所需的节点或代理组"}
			}
			defer closeGraph()
			for name, proxy := range local {
				if proxies[name] == nil {
					proxies[name] = proxy
				}
			}
		}
	}

	results := make([]int, len(names))
	var work sync.WaitGroup
	concurrency := make(chan struct{}, 6)
	for index, name := range names {
		concurrency <- struct{}{}
		work.Add(1)
		go func(index int, name string) {
			defer work.Done()
			defer func() { <-concurrency }()
			if kind == "entry" {
				if servers[name] == "" {
					results[index] = probeUnavailable
					return
				}
				ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
				defer cancel()
				started := time.Now()
				addresses, err := net.DefaultResolver.LookupNetIP(ctx, "ip6", servers[name])
				if err == nil && len(addresses) > 0 {
					results[index] = max(1, int(time.Since(started).Milliseconds()))
				} else {
					results[index] = failedProbe(ctx, err)
				}
				return
			}
			proxy := proxies[name]
			if proxy == nil {
				results[index] = probeUnavailable
				return
			}
			// Keep manual test results out of live proxy-group health history.
			results[index] = measureNode(adapter.NewProxy(proxy.Adapter()), kind, ipv6)
		}(index, name)
	}
	work.Wait()
	delays := make(map[string]int, len(names))
	for i, name := range names {
		delays[name] = results[i]
	}
	return reply{Delays: delays}
}

func measureNode(proxy constant.Proxy, kind string, ipv6 bool) int {
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	switch {
	case kind == "ipv6":
		return measureHTTPS(ctx, proxy, ipv6ProbeURL, "200")
	case kind == "ipv4" || ipv6:
		return measureHTTPS(ctx, proxy, ipv4ProbeURL, "200")
	default:
		primary, stop := context.WithTimeout(ctx, 5*time.Second)
		delay := measureHTTPS(primary, proxy, connectivityURL, "200-299")
		stop()
		if delay > 0 {
			return delay
		}
		return measureHTTPS(ctx, proxy, ipv4ProbeURL, "200")
	}
}

func failedProbe(ctx context.Context, err error) int {
	var timeout net.Error
	if errors.Is(ctx.Err(), context.DeadlineExceeded) ||
		(errors.As(err, &timeout) && timeout.Timeout()) {
		return probeTimeout
	}
	return probeConnectionFailed
}

func measureHTTPS(ctx context.Context, proxy constant.Proxy, target, status string) int {
	expected, _ := utils.NewUnsignedRanges[uint16](status)
	delay, err := proxy.URLTest(ctx, target, expected)
	if err != nil {
		return failedProbe(ctx, err)
	}
	if !proxy.AliveForTestUrl(target) {
		return probeUnexpectedStatus
	}
	return int(delay)
}

func defaultOutboundProxy(rules []constant.Rule, proxies map[string]constant.Proxy) constant.Proxy {
	// All VelaLink modes install a terminal MATCH rule for the session's default outbound.
	for _, rule := range rules {
		if rule.RuleType() == constant.MATCH {
			return proxies[rule.Adapter()]
		}
	}
	return nil
}

func verifyOutbound() reply {
	service.Lock()
	running := service.listener != nil
	service.Unlock()
	if !running {
		return reply{Error: "VPN 隧道已停止"}
	}
	client, err := routedHTTPSClient()
	if err != nil {
		mihomolog.Warnln("HTTPS verification could not load TLS configuration: %v", err)
		return reply{Error: "无法初始化 HTTPS 验证"}
	}
	targets := []struct {
		url    string
		status int
	}{
		{connectivityURL, http.StatusNoContent},
		{ipv4ProbeURL, http.StatusOK},
		{"https://www.cloudflare.com/cdn-cgi/trace", http.StatusOK},
		{"https://example.com/", http.StatusOK},
	}
	ctx, cancel := context.WithTimeout(context.Background(), 7*time.Second)
	defer cancel()
	results := make(chan int, len(targets))
	for _, target := range targets {
		go func(target string, status int) {
			results <- measureRoutedHTTPS(ctx, client, target, status)
		}(target.url, target.status)
	}
	for range targets {
		select {
		case delay := <-results:
			if delay > 0 {
				return reply{VerifiedDelay: delay}
			}
		case <-ctx.Done():
			return reply{Error: "按当前规则检测 HTTPS 超时"}
		}
	}
	return reply{Error: "按当前规则未取得预期的 HTTPS 响应"}
}

func routedHTTPSClient() (*mihomohttp.Client, error) {
	tlsConfig, err := ca.GetTLSConfig(ca.Option{})
	if err != nil {
		return nil, err
	}
	return &mihomohttp.Client{
		Transport: &mihomohttp.Transport{
			TLSClientConfig:   tlsConfig,
			DisableKeepAlives: true,
			DialContext: func(ctx context.Context, _, address string) (net.Conn, error) {
				if err := ctx.Err(); err != nil {
					return nil, err
				}
				// Use live rules and group selections without writing URL-test health data.
				return inner.HandleTcp(tunnel.Tunnel, address, "")
			},
		},
		CheckRedirect: func(*mihomohttp.Request, []*mihomohttp.Request) error { return mihomohttp.ErrUseLastResponse },
	}, nil
}

func measureRoutedHTTPS(ctx context.Context, client *mihomohttp.Client, target string, expected int) int {
	request, err := mihomohttp.NewRequestWithContext(ctx, mihomohttp.MethodGet, target, nil)
	if err != nil {
		return 0
	}
	started := time.Now()
	response, err := client.Do(request)
	if err != nil {
		if ctx.Err() == nil {
			mihomolog.Debugln("HTTPS verification %s: %v", target, err)
		}
		return 0
	}
	defer response.Body.Close()
	if response.StatusCode != expected {
		mihomolog.Debugln("HTTPS verification %s: HTTP %d, expected %d", target, response.StatusCode, expected)
		return 0
	}
	return max(1, int(time.Since(started).Milliseconds()))
}

//export VelaStop
func VelaStop() {
	service.Lock()
	defer service.Unlock()
	if service.listener == nil {
		return
	}
	VelaClose(nil)
	_ = service.listener.Close()
	service.listener = nil
	service.path = ""
	proxyListener.ReCreateMixed(0, tunnel.Tunnel)
	executor.Shutdown()
	underlay.Store(0)
	stopLog()
}

//export VelaLogs
func VelaLogs(home, offset *C.char) *C.char {
	start, _ := strconv.ParseInt(C.GoString(offset), 10, 64)
	return respond(readLogs(filepath.Join(C.GoString(home), "logs.txt"), start))
}

func readLogs(path string, start int64) reply {
	file, err := os.Open(path)
	if errors.Is(err, os.ErrNotExist) {
		return reply{Reset: start != 0}
	}
	if err != nil {
		return reply{Error: "日志暂不可用"}
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil {
		return reply{Error: "无法读取日志大小"}
	}
	size := info.Size()
	reset := start < 0 || start > size
	if reset {
		start = 0
	}
	tail := size-start > maxProfile
	if tail {
		start = size - maxProfile
	}
	if start == size {
		return reply{Next: start, Size: size, Reset: reset}
	}
	data := make([]byte, size-start)
	n, err := file.ReadAt(data, start)
	if err != nil && !errors.Is(err, io.EOF) {
		return reply{Error: "无法读取日志内容"}
	}
	data = data[:n]
	if n != int(size-start) {
		// Truncated after Stat. Read the new contents on the next poll.
		return reply{Reset: true}
	}
	end := bytes.LastIndexByte(data, '\n') + 1
	result := reply{Next: start + int64(end), Size: size, Reset: reset}
	if tail {
		first := bytes.IndexByte(data, '\n')
		if first < 0 {
			return result
		}
		data = data[first+1:]
	}
	if last := bytes.LastIndexByte(data, '\n'); last >= 0 {
		result.Lines = strings.Split(string(data[:last]), "\n")
	}
	return result
}

//export VelaClearLogs
func VelaClearLogs(home *C.char) *C.char {
	err := os.Truncate(filepath.Join(C.GoString(home), "logs.txt"), 0)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return respond(reply{Error: "无法清空日志"})
	}
	return respond(reply{})
}

//export VelaStats
func VelaStats() *C.char {
	up, down := statistic.DefaultManager.Now()
	totalUp, totalDown := statistic.DefaultManager.Total()
	result := reply{Up: up, Down: down, Total: totalUp + totalDown, Upload: totalUp, Download: totalDown}
	if service.TryLock() {
		if service.listener != nil {
			result.PacketsIn, result.PacketsOut = service.listener.HarmonyPacketCounts()
		}
		service.Unlock()
	}
	statistic.DefaultManager.Range(func(connection statistic.Tracker) bool {
		result.Count++
		if len(result.Flows) < 200 {
			info := connection.Info()
			meta := info.Metadata
			result.Flows = append(result.Flows, flow{connection.ID(), meta.Host,
				meta.RemoteAddress(), meta.NetWork.String(), info.Rule, info.Chain, info.UploadTotal.Load(), info.DownloadTotal.Load(), info.Start})
		}
		return true
	})
	return respond(result)
}

func main() {}
