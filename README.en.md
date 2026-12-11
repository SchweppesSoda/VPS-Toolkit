# VPS Toolkit

[简体中文](./README.md) | English

This repository maintains PO0 forwarding and official reporting clients, Debian reinstallation tools, a REALITY destination finder and a ForwardX adapter for NAT hosts.

## Project Entry Points

| Task | Guide |
| --- | --- |
| Manage PO0 forwarding, the LAN update mirror or the six official reporting clients | [Components and installation](scripts/po0/relay/README.md) · [Migrate existing devices](scripts/po0/relay/README.md#已有设备迁移) |
| Set up the PO0 firewall on a phone | [Egern](scripts/po0/nftables/clients/egern/README.md) · [Stash](scripts/po0/nftables/clients/stash/README.md) · [Legacy Egern paths](scripts/po0/relay/egern/README.md) |
| Reinstall Debian on PO0 and overwrite the system disk | [Reinstallation guide](scripts/po0/reinstall/README.md) |
| Find or check a REALITY destination | [REALITY finder](scripts/vps/reality_dest_finder/README.md) |
| Record provider NAT mappings or supervise an agent on a host without systemd | [ForwardX NAT adapter](scripts/vps/forwardx/README.md) |
| Configure OpenSSH, the host firewall and native proxy services on a new VPS | [Agent deployment workflow](https://github.com/SchweppesSoda/proxy-vps-skills/tree/main/skills/vps-proxy-onboarding) · [Ports and firewall rules](scripts/vps/docs/vps-port-firewall-summary.md) |
| Install, upgrade or recover a gateway | [Proxy Gateway Plus](https://github.com/SchweppesSoda/proxy-gateway-plus) |

## Releases and Downloads

Download the five PO0 scripts from the [latest release](https://github.com/SchweppesSoda/VPS-Toolkit/releases/latest) and the OpenWrt APK from its [versioned release in the download guide](scripts/po0/relay/README.md#下载与构建). Releases can contain scripts, the APK or both. [Release scope](scripts/po0/relay/README.md#选择发布范围) · [All releases](https://github.com/SchweppesSoda/VPS-Toolkit/releases)

- Download the scripts and `checksums.txt` from the same release on a machine with GitHub access. Verify the checksums and inspect the scripts before transferring them. PO0 authenticates updates from the LAN Worker's HTTP mirror with a nonce and HMAC.
- Egern, Stash and standalone tools use the raw paths in their guides. The old raw PO0 executable links and GitHub Pages are disabled.
- Reporting clients query the official API before sending updates. Save account names, slots, toggles, intervals and network settings before migration. Custom allowlists, receivers, DDNS, WebAuth, source learning and resource jobs have been retired. [Legacy archive](https://github.com/SchweppesSoda/VPS-Toolkit/releases/tag/archive/po0-full-20260907.1)

## Minimal Examples

Run the verified file as root on the corresponding host. Confirm console or recovery access before reinstalling the OS or changing SSH, firewall rules or routes.

| Host | First run | Later use |
| --- | --- | --- |
| PO0 | [Download the manager](https://github.com/SchweppesSoda/VPS-Toolkit/releases/latest/download/nftables-relay-manager.sh) and run `bash /root/nftables-relay-manager.sh` | Use the menu to manage forwarding and updates |
| LAN Worker | [Download the worker](https://github.com/SchweppesSoda/VPS-Toolkit/releases/latest/download/po0-lan-client.sh) and run `bash ./po0-lan-client.sh` | `po0-lan-client --menu` |

## Document Index

- [PO0 overview](scripts/po0/README.md) · [Manager internals](scripts/po0/relay/po0-relay-technical.md) · [Changelog](scripts/po0/relay/CHANGELOG.md)
- [Repository maintenance](./AGENTS.md) · [Runtime and clients](docs/agent-maintenance/po0-runtime.md) · [Build and release](docs/agent-maintenance/po0-release.md) · [Script development and validation](docs/agent-maintenance/script-development.md)
- [CustomRules](https://github.com/SchweppesSoda/CustomRules) maintains public rules and general client modules. [proxy-vps-skills](https://github.com/SchweppesSoda/proxy-vps-skills) maintains agent workflows and audits.

Runtime code lives under `scripts/`, offline build and validation tools under `tools/po0/`, and temporary output under `.tmp/`. Keep credentials, node links, subscriptions, host configurations, exports and recovery material in restricted storage.

## License

MIT
