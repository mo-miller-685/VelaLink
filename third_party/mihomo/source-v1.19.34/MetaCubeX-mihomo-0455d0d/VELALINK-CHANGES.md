# VelaLink downstream changes

Upstream: MetaCubeX/mihomo v1.19.34, commit 0455d0d28c4526937380505153e65a843d8612e8.

VelaLink changed these files in December 2026:

- `config/config.go`: preserve routing context and configuration behavior for the client.
- `listener/sing_tun/server_notwindows.go`: distinguish the platform-specific TUN implementations.
- `listener/sing_tun/server_openharmony.go`: supply the OpenHarmony TUN adapter.

Some upstream documentation examples, tests, and test fixtures containing example credentials or keys are omitted. Obtain them from the upstream commit to run the full upstream suite. Applicable license and copyright notices are retained.
