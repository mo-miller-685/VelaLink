package main

import (
	"context"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	mihomohttp "github.com/metacubex/http"
	"github.com/metacubex/mihomo/adapter/outboundgroup"
	"github.com/metacubex/mihomo/component/profile/cachefile"
	constant "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/executor"
	"github.com/metacubex/mihomo/tunnel"
)

func TestMain(m *testing.M) {
	home, err := os.MkdirTemp("", "velalink-core-tests-")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	constant.SetHomeDir(home)
	cache := cachefile.Cache()
	code := m.Run()
	_ = cache.Close()
	_ = os.RemoveAll(home)
	os.Exit(code)
}

func TestConfiguredDefaultOutbound(t *testing.T) {
	const profile = `
proxies:
  - { name: VELALINK-SELECTED, type: socks5, server: 127.0.0.1, port: 1080 }
proxy-groups:
  - { name: Other, type: select, proxies: [DIRECT] }
  - { name: Route, type: select, proxies: [VELALINK-SELECTED] }
rules:
  - DOMAIN,localhost,DIRECT
`
	for _, target := range []string{"Route", "VELALINK-SELECTED", "DIRECT"} {
		t.Run(target, func(t *testing.T) {
			cfg, err := executor.ParseWithBytes([]byte(profile + "  - MATCH," + target + "\n"))
			if err != nil {
				t.Fatal(err)
			}
			want := cfg.Proxies[target]
			if got := defaultOutboundProxy(cfg.Rules, cfg.Proxies); want == nil || got != want {
				t.Fatalf("default outbound = %v, want %q", got, target)
			}
			delete(cfg.Proxies, target)
			if got := defaultOutboundProxy(cfg.Rules, cfg.Proxies); got != nil {
				t.Fatalf("default outbound must be missing for %q, got %v", target, got)
			}
		})
	}
}

func TestProxyProviderRefreshChangesLiveGroup(t *testing.T) {
	var changed atomic.Bool
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		name := "first"
		if changed.Load() {
			name = "second"
		}
		fmt.Fprintf(w, "proxies:\n  - {name: %s, type: socks5, server: 127.0.0.1, port: 1080}\n", name)
	}))
	defer server.Close()
	dir := t.TempDir()
	path := filepath.Join(dir, "profile.yaml")
	source := fmt.Sprintf(`
proxy-providers:
  remote: {type: http, url: %q}
proxy-groups:
  - {name: Route, type: select, use: [remote]}
rules: ["MATCH,Route"]
`, server.URL)
	if err := os.WriteFile(path, []byte(source), 0600); err != nil {
		t.Fatal(err)
	}
	parsed, err := profile(path)
	if err != nil {
		t.Fatal(err)
	}
	if groups := describeGroups(parsed, parsed.Proxies); len(groups) != 1 || !slices.Equal(groups[0].Members, []string{"first"}) {
		t.Fatalf("offline group preview: %+v", groups)
	}
	before := constant.Path.HomeDir()
	constant.SetHomeDir(dir)
	defer constant.SetHomeDir(before)
	data, err := configProfileBytes(parsed, "first", 12, 0, options{DNS: []string{"1.1.1.1"}, MTU: 1400})
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := executor.ParseWithBytes(data)
	if err != nil {
		t.Fatal(err)
	}
	cfg.General.Tun.Enable = false
	executor.ApplyConfig(cfg, true)
	t.Cleanup(executor.Shutdown)
	changed.Store(true)
	if result := updateProvider(tunnel.Providers()["remote"]); result.Error != "" {
		t.Fatal(result.Error)
	}
	groups := runtimeGroups(tunnel.Proxies())
	if len(groups) != 1 || !slices.Equal(groups[0].Members, []string{"second"}) {
		t.Fatalf("running group after native refresh: %+v", groups)
	}
}

func TestOverrideValidationUsesMihomoAndNamedExits(t *testing.T) {
	parsed := parsedProfile{
		Proxies:       []map[string]any{{"type": "socks5", "name": "Node", "server": "127.0.0.1", "port": 1080}},
		Groups:        []map[string]any{{"type": "select", "name": "Route", "proxies": []string{"Node"}}},
		RuleProviders: map[string]any{"local": map[string]any{"type": "inline"}},
	}
	text := "IP-CIDR,192.0.2.0/24,Route,no-resolve\nRULE-SET,local,Node\nDOMAIN,example.com,DIRECT"
	rules, err := parseOverrides(text, &parsed)
	if err != nil || strings.Join(rules, "\n") != text {
		t.Fatalf("valid overrides: %v, %v", rules, err)
	}
	for _, invalid := range []string{"IP-CIDR,garbage,Route", "DOMAIN,example.com,Gone", "RULE-SET,missing,Node"} {
		if _, err := parseOverrides(invalid, &parsed); err == nil {
			t.Fatalf("override %q should have failed", invalid)
		}
	}
}

func TestGroupEditorPreservesProfileSectionsAndRejectsCycle(t *testing.T) {
	path := filepath.Join(t.TempDir(), "config.yaml")
	source := `
proxies: [{name: Node, type: socks5, server: 127.0.0.1, port: 1080}]
proxy-groups:
  - {name: Existing, type: select, proxies: [Node]}
rules: ["MATCH,Existing"]
`
	if err := os.WriteFile(path, []byte(source), 0600); err != nil {
		t.Fatal(err)
	}
	edit := groupEdit{Path: path, Name: "New", Type: "url-test", Members: []string{"Existing", "Node"}}
	result := editProfileGroup("editGroup", edit)
	if result.Error != "" || !strings.Contains(result.Source, "MATCH,Existing") || !strings.Contains(result.Source, "url-test") {
		t.Fatalf("group edit: %+v", result)
	}
	if err := os.WriteFile(path, []byte(result.Source), 0600); err != nil {
		t.Fatal(err)
	}
	result = editProfileGroup("editGroup",
		groupEdit{Path: path, Name: "Existing", Type: "select", Existing: true, Members: []string{"New"}})
	if result.Error == "" {
		t.Fatal("group cycle should have failed")
	}
}

func TestNativeVlessKeepsConfiguredTransport(t *testing.T) {
	node := normalizeNode(map[string]any{"type": "vless", "server": "example.com", "network": "ws", "tls": false})
	if node["tls"] != false || node["flow"] != nil || node["reality-opts"] != nil {
		t.Fatalf("changed native VLESS options: %v", node)
	}
}

func TestProfileNetworkKeepsPlatformDNSListenerSettings(t *testing.T) {
	parsed := parsedProfile{
		Proxies: []map[string]any{{"name": "Node", "type": "socks5", "server": "127.0.0.1", "port": 1080}},
		Raw: map[string]any{
			"dns": map[string]any{"enable": false, "listen": "0.0.0.0:5353", "ipv6": false, "nameserver": []string{"8.8.8.8"}},
			"ntp": map[string]any{"enable": true, "server": "time.example.com"},
		},
	}
	opts := options{DNS: []string{"1.1.1.1"}, MTU: 1400, ProfileNetwork: true}
	data, err := configProfileBytes(parsed, "Node", 10, 0, opts)
	if err != nil {
		t.Fatal(err)
	}
	var config map[string]any
	if err := json.Unmarshal(data, &config); err != nil {
		t.Fatal(err)
	}
	dns := config["dns"].(map[string]any)
	if dns["enable"] != true || dns["listen"] != nil || dns["ipv6"] != true ||
		dns["nameserver"].([]any)[0] != "8.8.8.8" || config["ntp"] == nil {
		t.Fatalf("profile network overrides: %s", data)
	}
}

func TestRoutedHTTPSUsesLiveRulesAndGroup(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/redirect" {
			http.Redirect(w, r, "/", http.StatusFound)
			return
		}
		if r.Method != http.MethodGet {
			w.WriteHeader(http.StatusMethodNotAllowed)
			return
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	defer server.Close()
	cfg, err := executor.ParseWithBytes([]byte(`
proxy-groups:
  - { name: Route, type: select, proxies: [DIRECT, REJECT] }
rules:
  - IP-CIDR,127.0.0.1/32,Route,no-resolve
  - MATCH,REJECT
`))
	if err != nil {
		t.Fatal(err)
	}
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	tunnel.UpdateRules(cfg.Rules, cfg.SubRules, cfg.RuleProviders)
	tunnel.SetMode(tunnel.Rule)
	tunnel.OnRunning()
	t.Cleanup(tunnel.OnSuspend)
	client, err := routedHTTPSClient()
	if err != nil {
		t.Fatal(err)
	}
	certs := x509.NewCertPool()
	certs.AddCert(server.Certificate())
	client.Transport.(*mihomohttp.Transport).TLSClientConfig.RootCAs = certs
	probe := func(path string) int {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		return measureRoutedHTTPS(ctx, client, server.URL+path, http.StatusNoContent)
	}
	if delay := probe(""); delay == 0 {
		t.Fatal("the specific allow rule should take precedence over MATCH,REJECT")
	}
	if delay := probe("/redirect"); delay != 0 {
		t.Fatal("an unexpected redirect must not count as a valid probe response")
	}
	if err := setGroup(cfg.Proxies, "Route", "REJECT"); err != nil {
		t.Fatal(err)
	}
	if delay := probe(""); delay != 0 {
		t.Fatal("the probe should fail after the active group is switched to REJECT")
	}
}

func TestProbeGraphResolvesDialerGroup(t *testing.T) {
	requests := make(chan string, 1)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case requests <- r.Method:
		default:
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer server.Close()
	host, port, err := net.SplitHostPort(strings.TrimPrefix(server.URL, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	parsed := parsedProfile{
		Proxies: []map[string]any{
			{"name": "Target", "type": "http", "server": host, "port": port, "dialer-proxy": "Bootstrap"},
		},
		Groups: []map[string]any{
			{"name": "Bootstrap", "type": "select", "proxies": []string{"DIRECT"}},
		},
	}
	graph, closeGraph, err := localProbeGraph(parsed, false)
	if err != nil {
		t.Fatal(err)
	}
	defer closeGraph()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	conn, err := graph["Target"].DialContext(ctx, &constant.Metadata{Host: "example.invalid", DstPort: 443})
	if err != nil {
		t.Fatal(err)
	}
	_ = conn.Close()
	if method := <-requests; method != http.MethodConnect {
		t.Fatalf("expected CONNECT through the dialer group, got %s", method)
	}
}

func TestNodeProbeReportsUnexpectedStatus(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	defer server.Close()
	graph, closeGraph, err := localProbeGraph(parsedProfile{}, false)
	if err != nil {
		t.Fatal(err)
	}
	defer closeGraph()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	if result := measureHTTPS(ctx, graph["DIRECT"], server.URL, "204"); result != probeUnexpectedStatus {
		t.Fatalf("expected response status diagnosis, got %d", result)
	}
	if result := measureHTTPS(ctx, graph["DIRECT"], server.URL, "200-299"); result <= 0 {
		t.Fatalf("expected positive delay for a successful HTTP response, got %d", result)
	}
}

func TestSetGroupUsesMihomoAdapter(t *testing.T) {
	for _, kind := range []string{"select", "url-test", "fallback"} {
		t.Run(kind, func(t *testing.T) {
			cfg, err := executor.ParseWithBytes([]byte(fmt.Sprintf(`
proxy-groups:
  - { name: Route, type: %s, proxies: [DIRECT, REJECT], url: https://example.com/ }
rules: ["MATCH,Route"]
`, kind)))
			if err != nil {
				t.Fatal(err)
			}
			if err := setGroup(cfg.Proxies, "Route", "REJECT"); err != nil {
				t.Fatal(err)
			}
			group := cfg.Proxies["Route"].Adapter().(outboundgroup.ProxyGroup)
			if got := group.Now(); got != "REJECT" {
				t.Fatalf("selected %q, want REJECT", got)
			}
			if err := setGroup(cfg.Proxies, "Route", "missing"); err == nil || group.Now() != "REJECT" {
				t.Fatal("a missing member must leave the active selection intact")
			}
		})
	}
}

func TestRuleModePreservesMatchWithOrWithoutGroups(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "profile.yaml")
	node := `proxies: [{ name: Node, type: socks5, server: 127.0.0.1, port: 1080 }]` + "\n"
	for _, groups := range []string{"", `proxy-groups: [{ name: Route, type: select, proxies: [DIRECT, Node] }]` + "\n"} {
		for _, target := range []string{"DIRECT", "REJECT", "Node"} {
			data := node + groups + `rule-providers:
  local: { type: inline, behavior: domain, payload: [example.com] }
rules:
  - RULE-SET,local,Node
  - MATCH,` + target + "\n"
			if err := os.WriteFile(path, []byte(data), 0o600); err != nil {
				t.Fatal(err)
			}
			config, err := configBytes(path, "Node", 42, 0, options{DNS: []string{"1.1.1.1"}, MTU: 1400})
			if err != nil {
				t.Fatal(err)
			}
			cfg, err := executor.ParseWithBytes(config)
			if err != nil {
				t.Fatal(err)
			}
			if len(cfg.RuleProviders) != 1 || cfg.Rules[len(cfg.Rules)-2].RuleType() != constant.RuleSet {
				t.Fatal("the subscription's RULE-SET was not preserved")
			}
			if got := defaultOutboundProxy(cfg.Rules, cfg.Proxies); got == nil || got.Name() != target {
				t.Fatalf("default outbound = %v, want %q", got, target)
			}
		}
	}
}

func TestDomainOverridesPrecedeSubscriptionWithoutReplacingCatchAll(t *testing.T) {
	path := filepath.Join(t.TempDir(), "profile.yaml")
	const source = `
proxies: [{name: Node, type: socks5, server: 127.0.0.1, port: 1080}]
rules: ["DOMAIN,example.com,Node", "MATCH,Node"]
`
	if err := os.WriteFile(path, []byte(source), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path+".rules", []byte("DOMAIN,example.com,REJECT"), 0o600); err != nil {
		t.Fatal(err)
	}
	opts := options{DNS: []string{"1.1.1.1"}, MTU: 1400, DnsPolicies: map[string]string{"+.example.com": "system"}}
	for _, policy := range []int{0, 1} {
		data, err := configBytes(path, "Node", 42, policy, opts)
		if err != nil {
			t.Fatal(err)
		}
		cfg, err := executor.ParseWithBytes(data)
		if err != nil {
			t.Fatal(err)
		}
		var targets []string
		for _, rule := range cfg.Rules {
			if rule.Payload() == "example.com" {
				targets = append(targets, rule.Adapter())
			}
		}
		if (policy == 0 && !slices.Equal(targets, []string{"REJECT", "Node"})) || (policy == 1 && len(targets) != 0) {
			t.Fatalf("policy %d routed example.com to %v", policy, targets)
		}
		if proxy := defaultOutboundProxy(cfg.Rules, cfg.Proxies); proxy == nil ||
			(policy == 0 && proxy.Name() != "Node") || proxy.Name() == "REJECT" {
			t.Fatalf("policy %d has unexpected default outbound %v", policy, proxy)
		}
	}
}

func TestProviderCacheIsScopedToProfile(t *testing.T) {
	dir := t.TempDir()
	managedPath := filepath.Join(dir, "profile-a.yaml")
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "proxies: [{ name: %s, type: socks5, server: 127.0.0.1, port: 1080 }]", filepath.Base(r.URL.Path))
	}))
	defer fixture.Close()
	for _, name := range []string{"a", "b"} {
		path := filepath.Join(dir, "profile-"+name+".yaml")
		definition := fmt.Sprintf("proxy-providers:\n  Shared: {type: http, url: %q, path: %q}\n", fixture.URL+"/"+name, managedPath)
		if err := os.WriteFile(path, []byte(definition), 0o600); err != nil {
			t.Fatal(err)
		}
		parsed, err := profile(path)
		if err != nil {
			t.Fatal(err)
		}
		if !slices.Equal(parsed.ProviderNodes["Shared"], []string{name}) {
			t.Fatalf("profile %q read the wrong provider: %v", name, parsed.ProviderNodes)
		}
	}
	fixture.Close()
	parsed, err := profile(managedPath)
	if err != nil || !slices.Equal(parsed.ProviderNodes["Shared"], []string{"a"}) {
		t.Fatalf("profile a should reload its own cache: %v, %v", parsed.ProviderNodes, err)
	}
}

func TestReadLogsAfterTruncate(t *testing.T) {
	path := filepath.Join(t.TempDir(), "logs.txt")
	file, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		t.Fatal(err)
	}
	defer file.Close()
	if _, err := file.WriteString("上一条日志\n未结束"); err != nil {
		t.Fatal(err)
	}
	first := readLogs(path, 0)
	if !slices.Equal(first.Lines, []string{"上一条日志"}) || first.Next != int64(len("上一条日志\n")) {
		t.Fatalf("unexpected first read: %+v", first)
	}
	if err := os.Truncate(path, 0); err != nil {
		t.Fatal(err)
	}
	if _, err := file.WriteString("新日志\n"); err != nil {
		t.Fatal(err)
	}
	next := readLogs(path, first.Next)
	if !next.Reset || !slices.Equal(next.Lines, []string{"新日志"}) {
		t.Fatalf("unexpected read after truncate: %+v", next)
	}
}

func TestLogSessionsKeepPriorConnections(t *testing.T) {
	home := t.TempDir()
	defer stopLog()
	startLog(home)
	logState.Lock()
	appendLog("INFO", "first session")
	first := logState.session
	logState.Unlock()
	for fmt.Sprint(time.Now().UnixMilli()) == first {
		time.Sleep(time.Millisecond)
	}
	startLog(home)
	logState.Lock()
	appendLog("ERROR", "second session\ncontinued")
	second := logState.session
	logState.Unlock()
	lines := readLogs(filepath.Join(home, "logs.txt"), 0).Lines
	if !slices.ContainsFunc(lines, func(line string) bool { return strings.Contains(line, "\t"+first+"\tINFO first session") }) ||
		!slices.ContainsFunc(lines, func(line string) bool {
			return strings.Contains(line, "\t"+second+"\tERROR second session\\ncontinued")
		}) {
		t.Fatalf("sessions not retained independently: %q", lines)
	}
}

func TestEndpointCountriesAreIndependentOfProfiles(t *testing.T) {
	var downloads atomic.Int32
	fixture := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { downloads.Add(1) }))
	defer fixture.Close()
	path := filepath.Join(t.TempDir(), "profile.yaml")
	content := fmt.Sprintf(`proxies:
  - {name: sample, type: socks5, server: 8.8.8.8, port: 1080}
  - {name: lan, type: socks5, server: 192.168.1.1, port: 1080}
proxy-providers:
  absent: {type: http, url: %q}
`, fixture.URL)
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	_, thisFile, _, _ := runtime.Caller(0)
	database := filepath.Join(filepath.Dir(thisFile), "../entry/src/main/resources/rawfile/mihomo/geoip.metadb")
	query, _ := json.Marshal(nodeEndpointQuery{Path: path, Names: []string{"sample", "lan"}})
	first := nodeEndpoints(string(query))
	if first.Error != "" || first.Endpoints["sample"] != "8.8.8.8" || first.Endpoints["lan"] != "192.168.1.1" || downloads.Load() != 0 {
		t.Fatalf("unexpected node endpoints: %+v, provider requests: %d", first, downloads.Load())
	}
	other := filepath.Join(t.TempDir(), "other.yaml")
	content = `proxies:
  - {name: lan, type: socks5, server: 8.8.8.8, port: 2080}
  - {name: sample, type: socks5, server: 192.168.1.1, port: 2080}
`
	if err := os.WriteFile(other, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	query, _ = json.Marshal(nodeEndpointQuery{Path: other, Names: []string{"sample", "lan"}})
	second := nodeEndpoints(string(query))
	query, _ = json.Marshal(endpointCountryQuery{Database: database, Endpoints: []string{"8.8.8.8", "192.168.1.1"}})
	countries := endpointCountries(string(query))
	if second.Error != "" || countries.Error != "" || countries.Countries[first.Endpoints["sample"]] != "US" ||
		countries.Countries[second.Endpoints["lan"]] != "US" || countries.Countries[second.Endpoints["sample"]] != "" {
		t.Fatalf("country should follow the IP across profiles: %+v, %+v", second, countries)
	}
}
