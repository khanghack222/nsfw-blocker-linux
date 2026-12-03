# Contributing to nsfw-blocker-linux

Contributions are welcome!

## Adding blocked domains or search keywords
1. Add explicit adult/NSFW domains to `configs/update-adblock-dns` and `configs/chromium/privacy-nsfw.json` / `configs/firefox/policies.json`.
2. Add unambiguous search keywords to `chromium-extension/nsfw-search-guard/rules.json`.
3. For Vietnamese-specific domains, consider contributing directly to [khanghack222/vn-blocklist](https://github.com/khanghack222/vn-blocklist).

## Checks before opening a PR
- Run `bash -n install.sh uninstall.sh status.sh lock.sh configs/update-adblock-dns`
- Validate all JSON files with `python3 -m json.tool`
- Run `./status.sh` after testing `sudo ./install.sh`
