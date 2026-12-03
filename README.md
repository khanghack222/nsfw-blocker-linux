<div align="center">
  <img src="assets/hero.svg" alt="NSFW Blocker & Privacy Guard" width="100%">
</div>

<h1 align="center">NSFW Blocker &amp; Privacy Guard</h1>

<p align="center">
  <b>Block porn at the DNS layer, seal the configuration, and make relapsing cost real time.</b><br>
  Linux · Windows 10/11 · one command · MIT
</p>

<p align="center">
  <a href="https://github.com/khanghack222/nsfw-blocker-linux/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/khanghack222/nsfw-blocker-linux/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="License" src="https://img.shields.io/badge/license-MIT-22c55e?style=flat-square">
  <img alt="Platforms" src="https://img.shields.io/badge/platform-Linux%20%7C%20Windows%2010%2F11-0ea5e9?style=flat-square">
  <a href="https://github.com/khanghack222/nsfw-blocker-linux/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/khanghack222/nsfw-blocker-linux?style=flat-square&color=f59e0b"></a>
  <a href="README.vi.md"><img alt="Tiếng Việt" src="https://img.shields.io/badge/README-Tiếng%20Việt-dc2626?style=flat-square"></a>
</p>

---

Most content filters fail the same way: **they are one command away from off.**

Switch the DNS server, open an incognito window, delete a single line from `/etc/hosts` — done. This repo is built for the other failure mode: the 2 a.m. impulse. Five layers of blocking, a guard that puts every layer back within seconds, and a lock mode where removing the guard costs **days**.

```
Browser policy  →  DNS  →  firewall  →  search guard      all inside
        ↑                                                  nsfw-guard
        └──────── verified seal · auto-restore · time penalty
```

## Quick start

**Linux** — Debian, Ubuntu, Mint, Fedora, Arch, openSUSE:

```bash
curl -fsSL https://raw.githubusercontent.com/khanghack222/nsfw-blocker-linux/main/install.sh | sudo bash
```

**Windows 10 / 11** — PowerShell as Administrator:

```powershell
git clone https://github.com/khanghack222/nsfw-blocker-linux.git
cd nsfw-blocker-linux\windows
Set-ExecutionPolicy -Scope Process Bypass -Force
.\install.ps1
```

Then check the machine actually blocks what it claims:

```bash
./status.sh          # Linux
.\status.ps1         # Windows
```

## Why it is hard to undo

| Attack | What happens |
|---|---|
| Edit or delete a config file | Restored from a SHA-256 sealed copy within seconds (Linux: 5 s loop; Windows: 5 min task) |
| `chattr -i` then edit | Attribute is put back, file restored, tamper logged |
| `systemctl stop` / disable the guard | Second timer and a cron anchor turn it back on |
| `nft flush ruleset` | Ruleset reloaded from `/etc/nftables.conf` |
| Trim the DNS blocklist | Line count is checked; the updater refetches |
| Roll the clock back | `MaxSeen` only moves forward; >15 min back is logged and penalised |
| Hand-edit the lock state | HMAC-SHA256 signature fails, state is replaced by the signed copy |
| Delete the state registry key (Windows) | Signed replica in the sealed folder is read instead |
| Delete a scheduled task (Windows) | Each task recreates the other on its next run |

Every tamper adds **1 day** on top of the lock, capped at 7 days. The lock itself is capped at 365 days from the moment it was set, and a corrupted state file **unlocks** instead of bricking the machine.

## Lock mode

```bash
sudo ./lock.sh 30            # 30 days, prints a 16-character recovery token
sudo ./lock.sh 90 --strict   # also blocks sudo shell / chattr / nft / systemctl
```

```powershell
.\lock.ps1 -Days 30
```

Write the token down and keep it away from the machine. It is the only way out before the timer runs out:

```bash
sudo nsfw-recovery --status
sudo nsfw-recovery --token <token>
sudo ./uninstall.sh --token <token>
```

```powershell
.\lock.ps1 -Status
.\lock.ps1 -Unlock <token>
.\uninstall.ps1 -Token <token>
```

The token is stored as a salted hash inside the signed state — you can re-read it with `lock.ps1 -Token` (admin only), but nobody can forge a new one by editing files.

## What is actually blocked

<div align="center"><img src="assets/layers.svg" alt="Defence layers" width="100%"></div>

1. **Local DNS** (`dnsmasq`): ~245,000 NSFW / adblock domains, Vietnamese 18+ mirrors (`vlxx.*`, `sextop1.*`, `phimsex.*`, `viet69.*`, `gaigu.*`, `thiendia*`, `hentaivn.*`…), the four adult TLDs, and public DoH endpoints. SafeSearch forced for Google, Bing, DuckDuckGo. Updated weekly by a systemd timer.
2. **Upstream family DNS**: `1.1.1.3` / `1.0.0.3` for every Wi-Fi/Ethernet connection, so domains that are not in the local list still get filtered.
3. **Firewall**: DoT (853) dropped; direct DNS (53) to the outside world dropped, loopback + LAN + family resolver allowed; IPv6 DNS leaks blocked. Linux uses its own `inet nsfw_guard` table — **never** `flush ruleset`, so Docker, libvirt, WireGuard and fail2ban rules survive.
4. **Browser policy**: `URLBlocklist` / `WebsiteFilter`, DoH off, SafeSearch, YouTube Restricted Mode, incognito and history off, Chrome Sync off.
5. **Search guard extension** (`declarativeNetRequest`, MV3): 84 rules over 11 engines (Google, YouTube, Bing, DuckDuckGo, Yahoo, Cốc Cốc, Brave, Ecosia, Startpage, Yandex), blocking explicit queries with `ERR_BLOCKED_BY_CLIENT` **before** the request leaves the browser — so nothing lands in Google My Activity.
6. **`nsfw-guard`**: the sealing, healing, penalty layer described above. Linux uses systemd + timer + cron; Windows uses two independent scheduled tasks.

## What it does **not** touch

- **Your other firewall rules.** A separate table only; no `flush ruleset`.
- **`apt` / `dpkg`.** `/etc/nftables.conf` is a package conffile, so `harden.sh` installs an APT hook that lifts `chattr +i` before every package operation and restores it afterwards. Without it, `apt upgrade` would fail with *Operation not permitted*.
- **Your DNS when the network is already broken.** Resolution is tested **before** the switch and again after; the old DNS is restored automatically if the new one fails. `uninstall.sh` also brings `systemd-resolved`'s stub listener back.
- **Popular domains.** Checked after install: no `google.com`, `youtube.com`, `facebook.com`, `github.com`, `cloudflare.com`, `wikipedia.org`, `reddit.com`, `microsoft.com`, `shopee.vn`, `vnexpress.net`. Only four bare TLDs are blocked.
- **Your machine, ever permanently.** 365-day ceiling, 7-day penalty cap, fail-open on corrupt state, updater cooldown so a broken network does not hammer anything.
- **Anything private.** No telemetry, no analytics, no account, no network calls except fetching public blocklists.

## FAQ

**Will it break my work VPN / split DNS?**
Linux: remove `configs/networkmanager/15-family-dns.conf` before installing. Windows: `.\install.ps1 -SkipDns` — the guard records the opt-out and never re-applies DNS. Blocking still works through hosts + browser policy.

**Does it slow the network down?**
`dnsmasq` runs locally with a 4,096-entry cache; the upstream resolver is Cloudflare. DNS is normally faster than stock.

**Docker / libvirt / Tailscale still work?**
Yes. nftables changes are scoped to one table, and VPN/virtual adapters are excluded from DNS changes on Windows.

**I forgot the token.**
The lock expires on its own (365 days maximum). Recovery without the token means Administrator/root work on the machine — which is the honest limit: **local root always wins.** The guard raises the cost, makes it visible, and bills time for it. It is not a jail for a determined admin.

**Is this spyware?**
No process reads your browsing history, sends nothing anywhere, and there is no server component. Read the code: it is shell and PowerShell.

**Does it support Windows 10?**
Yes, 19041+ (2004) and every Windows 11 build. See [`windows/README.md`](windows/README.md) for details, recovery and uninstall.

## Repo layout

```text
install.sh, uninstall.sh, status.sh, lock.sh, harden.sh   Linux entry points
configs/            dnsmasq, nftables, NetworkManager, browser policy, guard
chromium-extension/ MV3 search guard (84 DNR rules)
windows/            PowerShell port: installer, guard, lock, status, uninstall
tools/              sync-lists.py (single source of truth), check.sh (CI)
```

Block lists have **one source**: the `RULES` block in `configs/update-adblock-dns`. Everything else is generated, and CI fails if the generated files drift:

```bash
python3 tools/sync-lists.py --check
bash tools/check.sh
```

## Evidence

Real output from an installed machine (IPs vary by network):

```text
=== 1. System services ===
  NetworkManager:              active
  nftables:                    active
  adblock-dns-update.timer:    active
=== 2. NSFW DNS + SafeSearch check (@127.0.0.1) ===
  pornhub.com          -> NXDOMAIN
  xvideos.com          -> NXDOMAIN
  vlxx.dev             -> NXDOMAIN
  test.porn            -> NXDOMAIN
  dns.google           -> NXDOMAIN
  www.google.com       -> NOERROR    216.239.38.120
  youtube.com          -> NOERROR    142.250.199.238
=== 3. Direct DNS bypass attempt (@8.8.8.8) ===
;; communications error to 8.8.8.8#53: connection refused
```

Vietnamese domain lists for Pi-hole / AdGuard Home / OpenWrt live here: [khanghack222/vn-blocklist](https://github.com/khanghack222/vn-blocklist).

## One note about Google accounts

Nothing on a local machine can delete data already synced to Google's servers. If you used Chrome while signed in, turn off **Web & App Activity** at <https://myactivity.google.com/activitycontrols> and delete past activity.

---

<div align="center">

**If this kept you out of a bad tab at 2 a.m., leave a star — it is how the next person finds it.**

<a href="https://github.com/khanghack222/nsfw-blocker-linux/stargazers"><img src="https://img.shields.io/github/stars/khanghack222/nsfw-blocker-linux?style=for-the-badge&color=f59e0b" alt="Star this repo"></a>

[Tiếng Việt](README.vi.md) · [Windows guide](windows/README.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE)

</div>
