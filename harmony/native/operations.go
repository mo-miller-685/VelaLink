package main

import "C"

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/netip"
	"os"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/metacubex/mihomo/component/resolver"
	"github.com/metacubex/mihomo/constant"
	provider "github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/miekg/dns"
	"github.com/oschwald/maxminddb-golang"
	"go.yaml.in/yaml/v3"
)

const rulePageSize = 60

type ruleSummary struct {
	Index   int    `json:"index"`
	Type    string `json:"type"`
	Payload string `json:"payload"`
	Target  string `json:"target"`
	Hits    uint64 `json:"hits"`
}

type ruleQuery struct {
	Search string `json:"search"`
	Page   int    `json:"page"`
}

type providerSummary struct {
	Name      string     `json:"name"`
	Kind      string     `json:"kind"`
	Source    string     `json:"source"`
	Count     int        `json:"count"`
	Behavior  string     `json:"behavior,omitempty"`
	UpdatedAt *time.Time `json:"updatedAt,omitempty"`
}

type runtimeReply struct {
	Error     string            `json:"error,omitempty"`
	Version   string            `json:"version,omitempty"`
	Rules     []ruleSummary     `json:"rules,omitempty"`
	Total     int               `json:"total,omitempty"`
	PageSize  int               `json:"pageSize,omitempty"`
	Providers []providerSummary `json:"providers,omitempty"`
	Groups    []groupInfo       `json:"groups,omitempty"`
	DNS       *dnsResult        `json:"dns,omitempty"`
	Overrides []string          `json:"overrides,omitempty"`
	GroupEdit *groupEdit        `json:"groupEdit,omitempty"`
	Source    string            `json:"source,omitempty"`
	Endpoints map[string]string `json:"endpoints,omitempty"`
	Countries map[string]string `json:"countries,omitempty"`
}

type nodeEndpointQuery struct {
	Path  string   `json:"path"`
	Names []string `json:"names"`
}

type endpointCountryQuery struct {
	Database  string   `json:"database"`
	Endpoints []string `json:"endpoints"`
}

var ipCountryCache struct {
	sync.Mutex
	database string
	epoch    uint
	codes    map[netip.Addr]string
}

func nodeEndpoints(value string) runtimeReply {
	var query nodeEndpointQuery
	if json.Unmarshal([]byte(value), &query) != nil || len(query.Names) == 0 || len(query.Names) > 24 {
		return runtimeReply{Error: "Invalid node endpoint request"}
	}
	parsed, err := profileWithProviders(query.Path, false)
	if err != nil {
		return runtimeReply{Error: "Unable to read node endpoints"}
	}
	wanted := make(map[string]bool, len(query.Names))
	for _, name := range query.Names {
		wanted[name] = true
	}
	endpoints := make(map[string]string, len(wanted))
	for _, proxy := range parsed.Proxies {
		name, _ := proxy["name"].(string)
		if wanted[name] {
			delete(wanted, name)
			server, _ := proxy["server"].(string)
			if host := strings.ToLower(strings.Trim(server, "[] ")); host != "" && len(host) <= 253 {
				endpoints[name] = host
			}
		}
	}
	return runtimeReply{Endpoints: endpoints}
}

func endpointCountries(value string) runtimeReply {
	var query endpointCountryQuery
	if json.Unmarshal([]byte(value), &query) != nil || len(query.Endpoints) == 0 || len(query.Endpoints) > 24 {
		return runtimeReply{Error: "Invalid endpoint country request"}
	}
	database, err := maxminddb.Open(query.Database)
	if err != nil {
		return runtimeReply{Error: "Unable to open GeoIP database"}
	}
	defer database.Close()
	servers := make(map[string]bool, len(query.Endpoints))
	for _, host := range query.Endpoints {
		if host != "" && len(host) <= 253 {
			servers[host] = true
		}
	}
	countries := make(map[string]string)
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	var workers sync.WaitGroup
	var mu sync.Mutex
	jobs := make(chan string, len(servers))
	for host := range servers {
		jobs <- host
	}
	close(jobs)
	for worker := 0; worker < min(4, len(servers)); worker++ {
		workers.Add(1)
		go func() {
			defer workers.Done()
			for host := range jobs {
				country := endpointCountry(ctx, database, query.Database, host)
				if country != "" {
					mu.Lock()
					countries[host] = country
					mu.Unlock()
				}
			}
		}()
	}
	workers.Wait()
	return runtimeReply{Countries: countries}
}

func endpointCountry(ctx context.Context, database *maxminddb.Reader, databasePath, host string) string {
	var addresses []netip.Addr
	if addr, err := netip.ParseAddr(host); err == nil {
		addresses = []netip.Addr{addr}
	} else {
		addresses, _ = net.DefaultResolver.LookupNetIP(ctx, "ip", host)
	}
	country := ""
	for _, address := range addresses {
		code := cachedIPCountry(database, databasePath, address.Unmap())
		if code == "" {
			continue
		}
		if country != "" && country != code {
			return ""
		}
		country = code
	}
	return country
}

func cachedIPCountry(database *maxminddb.Reader, databasePath string, address netip.Addr) string {
	if !address.IsGlobalUnicast() || address.IsPrivate() {
		return ""
	}
	ipCountryCache.Lock()
	defer ipCountryCache.Unlock()
	if ipCountryCache.database != databasePath || ipCountryCache.epoch != database.Metadata.BuildEpoch {
		ipCountryCache.database = databasePath
		ipCountryCache.epoch = database.Metadata.BuildEpoch
		ipCountryCache.codes = make(map[netip.Addr]string)
	}
	if code, ok := ipCountryCache.codes[address]; ok {
		return code
	}
	if len(ipCountryCache.codes) >= 1024 {
		clear(ipCountryCache.codes)
	}
	code := ipCountry(database, address)
	ipCountryCache.codes[address] = code
	return code
}

func ipCountry(database *maxminddb.Reader, address netip.Addr) string {
	var record any
	if database.Lookup(address.AsSlice(), &record) != nil {
		return ""
	}
	code := ""
	switch entry := record.(type) {
	case string:
		code = entry
	case []any:
		for _, item := range entry {
			if value, ok := item.(string); ok && len(value) == 2 {
				code = value
				break
			}
		}
	case map[string]any:
		if country, ok := entry["country"].(map[string]any); ok {
			code, _ = country["iso_code"].(string)
		}
	}
	code = strings.ToUpper(code)
	if len(code) == 2 && code[0] >= 'A' && code[0] <= 'Z' && code[1] >= 'A' && code[1] <= 'Z' && code != "ZZ" {
		return code
	}
	return ""
}

type overrideRequest struct {
	Path string `json:"path"`
	Text string `json:"text"`
}

type groupEdit struct {
	Path     string   `json:"path,omitempty"`
	Name     string   `json:"name"`
	Type     string   `json:"type"`
	Members  []string `json:"members,omitempty"`
	Existing bool     `json:"existing"`
}

type dnsQuery struct {
	Name string `json:"name"`
	Type string `json:"type"`
}

type dnsResult struct {
	Status    string   `json:"status"`
	Answers   []string `json:"answers"`
	Authority []string `json:"authority"`
	Extra     []string `json:"extra"`
}

//export VelaCoreOperation
func VelaCoreOperation(action, value *C.char) *C.char {
	result := coreOperation(C.GoString(action), C.GoString(value))
	data, _ := json.Marshal(result)
	return C.CString(string(data))
}

func coreOperation(action, value string) runtimeReply {
	if action == "version" {
		return runtimeReply{Version: constant.Version}
	}
	if action == "nodeEndpoints" {
		return nodeEndpoints(value)
	}
	if action == "endpointCountries" {
		return endpointCountries(value)
	}
	if action == "validateOverrides" {
		var request overrideRequest
		if json.Unmarshal([]byte(value), &request) != nil {
			return runtimeReply{Error: "规则覆写参数无效"}
		}
		parsed, err := profile(request.Path)
		if err != nil {
			return runtimeReply{Error: err.Error()}
		}
		rules, err := parseOverrides(request.Text, &parsed)
		if err != nil {
			return runtimeReply{Error: err.Error()}
		}
		return runtimeReply{Overrides: rules}
	}
	if action == "readGroup" || action == "editGroup" {
		var request groupEdit
		if json.Unmarshal([]byte(value), &request) != nil {
			return runtimeReply{Error: "代理组参数无效"}
		}
		return editProfileGroup(action, request)
	}
	service.Lock()
	if service.listener == nil {
		service.Unlock()
		return runtimeReply{Error: "请先连接 VPN"}
	}
	switch action {
	case "providers", "updateRuleProvider", "updateProxyProvider", "checkProxyProvider":
		rules, proxies := tunnel.RuleProviders(), tunnel.Providers()
		service.Unlock()
		switch action {
		case "providers":
			return runtimeReply{Providers: summarizeProviders(rules, proxies)}
		case "updateRuleProvider":
			return updateProvider(rules[value])
		case "updateProxyProvider":
			return updateProvider(proxies[value])
		default:
			if p := proxies[value]; p != nil && p.VehicleType() != provider.Compatible {
				p.HealthCheck()
				return runtimeReply{}
			}
			return runtimeReply{Error: "该代理集合已不可用"}
		}
	case "rules":
		rules := tunnel.Rules()
		service.Unlock()
		return runtimeRules(rules, value)
	case "groups":
		if value != service.path {
			service.Unlock()
			return runtimeReply{Error: "当前会话使用的是另一份配置"}
		}
		proxies := tunnel.Proxies()
		service.Unlock()
		return runtimeReply{Groups: runtimeGroups(proxies)}
	case "queryDNS":
		activeResolver := resolver.DefaultResolver
		service.Unlock()
		return queryDNS(activeResolver, value)
	case "flushDNS":
		defer service.Unlock()
		resolver.ClearCache()
		return runtimeReply{}
	default:
		service.Unlock()
		return runtimeReply{Error: "不支持的内核操作"}
	}
}

func editProfileGroup(action string, request groupEdit) runtimeReply {
	data, err := os.ReadFile(request.Path)
	if err != nil || len(data) > maxProfile {
		return runtimeReply{Error: "无法读取配置"}
	}
	if decoded, ok := decodeSubscription(strings.TrimSpace(string(data))); ok {
		data = []byte(decoded)
	}
	var document yaml.Node
	if yaml.Unmarshal(data, &document) != nil || len(document.Content) != 1 || document.Content[0].Kind != yaml.MappingNode {
		return runtimeReply{Error: "结构化代理组编辑需要包含 proxies 或 proxy-providers 的 YAML 配置"}
	}
	root := document.Content[0]
	if yamlField(root, "proxies") == nil && yamlField(root, "proxy-providers") == nil {
		return runtimeReply{Error: "请先将节点保存为包含 proxies 的 YAML 配置"}
	}
	groups := yamlField(root, "proxy-groups")
	if groups != nil && groups.Kind != yaml.SequenceNode {
		return runtimeReply{Error: "proxy-groups 必须是 YAML 列表"}
	}
	if groups == nil {
		groups = &yaml.Node{Kind: yaml.SequenceNode, Tag: "!!seq"}
		root.Content = append(root.Content, &yaml.Node{Kind: yaml.ScalarNode, Value: "proxy-groups"}, groups)
	}
	request.Name = strings.TrimSpace(request.Name)
	if len(groups.Content) > 1000 {
		return runtimeReply{Error: "配置中的代理组超过 1000 个"}
	}
	var match *yaml.Node
	graph := make(map[string][]string)
	for _, group := range groups.Content {
		var entry groupEdit
		if name := yamlField(group, "name"); name != nil {
			entry.Name = name.Value
			if members := yamlField(group, "proxies"); members != nil {
				_ = members.Decode(&entry.Members)
			}
			graph[entry.Name] = entry.Members
			if entry.Name == request.Name {
				match = group
				if action == "readGroup" {
					if kind := yamlField(group, "type"); kind != nil {
						entry.Type = kind.Value
					}
					entry.Existing = true
					return runtimeReply{GroupEdit: &entry}
				}
			}
		}
	}
	if action == "readGroup" {
		return runtimeReply{Error: "找不到该代理组"}
	}
	if request.Name == "" || len(request.Name) > 256 || strings.ContainsAny(request.Name, ",\r\n") ||
		(request.Existing != (match != nil)) || len(request.Members) > 1000 {
		return runtimeReply{Error: "请输入唯一的代理组名称"}
	}
	switch request.Type {
	case "select", "url-test", "fallback", "load-balance":
	default:
		return runtimeReply{Error: "请选择可编辑的代理组类型"}
	}
	if match == nil {
		match = &yaml.Node{Kind: yaml.MappingNode, Tag: "!!map"}
		groups.Content = append(groups.Content, match)
		setYAMLField(match, "name", request.Name)
	}
	valid := map[string]bool{"DIRECT": true, "REJECT": true, "REJECT-DROP": true, "PASS": true, "PASS-RULE": true,
		"COMPATIBLE": true, "GLOBAL": true}
	if nodes := yamlField(root, "proxies"); nodes != nil {
		var entries []map[string]any
		if nodes.Decode(&entries) == nil {
			for _, node := range entries {
				if name, ok := node["name"].(string); ok {
					valid[name] = true
				}
			}
		}
	}
	if !request.Existing && valid[request.Name] {
		return runtimeReply{Error: "代理组名称与系统出站或节点重名"}
	}
	seen := make(map[string]bool, len(request.Members))
	for _, member := range request.Members {
		_, otherGroup := graph[member]
		if (!valid[member] && !otherGroup) || seen[member] {
			return runtimeReply{Error: fmt.Sprintf("成员 %q 不存在或重复", member)}
		}
		if member == "GLOBAL" {
			return runtimeReply{Error: "GLOBAL 会包含用户代理组，无法作为组内成员"}
		}
		seen[member] = true
	}
	if len(request.Members) == 0 &&
		yamlField(match, "use") == nil && yamlField(match, "include-all") == nil &&
		yamlField(match, "include-all-providers") == nil && yamlField(match, "include-all-proxies") == nil {
		return runtimeReply{Error: "请选择至少一个成员"}
	}
	graph[request.Name] = request.Members
	if groupCycle(request.Name, graph, make(map[string]bool), make(map[string]bool)) {
		return runtimeReply{Error: "代理组成员存在循环引用"}
	}
	setYAMLField(match, "type", request.Type)
	setYAMLField(match, "proxies", request.Members)
	if request.Type != "select" && yamlField(match, "url") == nil {
		setYAMLField(match, "url", connectivityURL)
		setYAMLField(match, "interval", 300)
	}
	updated, err := yaml.Marshal(&document)
	if err != nil || len(updated) > maxProfile {
		return runtimeReply{Error: "代理组配置无法保存或超过 2 MiB"}
	}
	return runtimeReply{Source: string(updated)}
}

func groupCycle(name string, graph map[string][]string, visiting, visited map[string]bool) bool {
	if visiting[name] {
		return true
	}
	if visited[name] {
		return false
	}
	visiting[name] = true
	for _, member := range graph[name] {
		if groupCycle(member, graph, visiting, visited) {
			return true
		}
	}
	delete(visiting, name)
	visited[name] = true
	return false
}

func yamlField(mapping *yaml.Node, key string) *yaml.Node {
	for i := 0; i+1 < len(mapping.Content) && mapping.Kind == yaml.MappingNode; i += 2 {
		if mapping.Content[i].Value == key {
			return mapping.Content[i+1]
		}
	}
	return nil
}

func setYAMLField(mapping *yaml.Node, key string, value any) {
	node := yamlField(mapping, key)
	if node == nil {
		node = new(yaml.Node)
		mapping.Content = append(mapping.Content, &yaml.Node{Kind: yaml.ScalarNode, Value: key}, node)
	}
	_ = node.Encode(value)
}

func runtimeGroups(proxies map[string]constant.Proxy) []groupInfo {
	groups := make([]groupInfo, 0)
	for name, proxy := range proxies {
		if name == "GLOBAL" {
			continue
		}
		group, ok := proxy.Adapter().(interface {
			Now() string
			Proxies() []constant.Proxy
		})
		if !ok {
			continue
		}
		members := make([]string, 0)
		for _, member := range group.Proxies() {
			members = append(members, member.Name())
		}
		kind := strings.ToLower(proxy.Adapter().Type().String())
		switch proxy.Adapter().Type() {
		case constant.Selector:
			kind = "select"
		case constant.URLTest:
			kind = "url-test"
		case constant.LoadBalance:
			kind = "load-balance"
		}
		groups = append(groups, groupInfo{Name: name, Type: kind, Members: members, Now: group.Now()})
	}
	sort.Slice(groups, func(i, j int) bool { return groups[i].Name < groups[j].Name })
	return groups
}

func runtimeRules(rules []constant.Rule, value string) runtimeReply {
	var query ruleQuery
	if json.Unmarshal([]byte(value), &query) != nil || query.Page < 0 ||
		query.Page > len(rules)/rulePageSize || len(query.Search) > 512 {
		return runtimeReply{Error: "规则查询参数无效"}
	}
	search := strings.ToLower(strings.TrimSpace(query.Search))
	first := query.Page * rulePageSize
	var result runtimeReply
	result.PageSize = rulePageSize
	for i, rule := range rules {
		kind, payload, target := rule.RuleType().String(), rule.Payload(), rule.Adapter()
		if search != "" && !strings.Contains(strings.ToLower(kind+" "+payload+" "+target), search) {
			continue
		}
		if result.Total >= first && len(result.Rules) < rulePageSize {
			row := ruleSummary{Index: i + 1, Type: kind, Payload: payload, Target: target}
			if wrapper, ok := rule.(constant.RuleWrapper); ok {
				row.Hits = wrapper.HitCount()
			}
			result.Rules = append(result.Rules, row)
		}
		result.Total++
	}
	return result
}

func summarizeProviders(rules map[string]provider.RuleProvider, proxies map[string]provider.ProxyProvider) []providerSummary {
	rows := make([]providerSummary, 0, len(rules)+len(proxies))
	for _, p := range proxies {
		if p.VehicleType() != provider.Compatible {
			rows = append(rows, summarizeProvider(p, p.Count(), ""))
		}
	}
	for _, p := range rules {
		rows = append(rows, summarizeProvider(p, p.Count(), p.Behavior().String()))
	}
	sort.Slice(rows, func(i, j int) bool {
		if rows[i].Kind != rows[j].Kind {
			return rows[i].Kind < rows[j].Kind
		}
		return rows[i].Name < rows[j].Name
	})
	return rows
}

func summarizeProvider(p provider.Provider, count int, behavior string) providerSummary {
	row := providerSummary{Name: p.Name(), Kind: p.Type().String(), Source: p.VehicleType().String(), Count: count, Behavior: behavior}
	if timed, ok := p.(interface{ UpdatedAt() time.Time }); ok {
		if updated := timed.UpdatedAt(); !updated.IsZero() {
			row.UpdatedAt = &updated
		}
	}
	return row
}

func updateProvider(p provider.Provider) runtimeReply {
	if p == nil || p.VehicleType() != provider.HTTP {
		return runtimeReply{Error: "只有 HTTP 集合支持在线更新"}
	}
	if err := p.Update(); err != nil {
		return runtimeReply{Error: "集合更新失败，请检查网络或查看运行日志"}
	}
	return runtimeReply{}
}

func queryDNS(activeResolver resolver.Resolver, value string) runtimeReply {
	var query dnsQuery
	if json.Unmarshal([]byte(value), &query) != nil {
		return runtimeReply{Error: "DNS 查询参数无效"}
	}
	name := dns.Fqdn(strings.TrimSpace(query.Name))
	_, valid := dns.IsDomainName(name)
	record, exists := dns.StringToType[strings.ToUpper(query.Type)]
	if !valid || name == "." || strings.ContainsAny(name, " /:@\\") || !exists || record == dns.TypeAXFR || record == dns.TypeIXFR {
		return runtimeReply{Error: "请输入有效域名和记录类型"}
	}
	if activeResolver == nil {
		return runtimeReply{Error: "内核 DNS 尚未启用"}
	}
	msg := new(dns.Msg).SetQuestion(name, record)
	ctx, cancel := context.WithTimeout(context.Background(), resolver.DefaultDNSTimeout)
	defer cancel()
	response, err := activeResolver.ExchangeContext(ctx, msg)
	if err != nil || response == nil {
		return runtimeReply{Error: "DNS 查询失败，请检查上游服务器或查看运行日志"}
	}
	status := dns.RcodeToString[response.Rcode]
	if status == "" {
		status = strconv.Itoa(response.Rcode)
	}
	return runtimeReply{DNS: &dnsResult{
		Status: status, Answers: dnsRecords(response.Answer), Authority: dnsRecords(response.Ns), Extra: dnsRecords(response.Extra),
	}}
}

func dnsRecords(records []dns.RR) []string {
	result := make([]string, 0, len(records))
	for _, record := range records {
		result = append(result, fmt.Sprint(record))
	}
	return result
}
