---
name: browser-ops
description: How to check a screen or drive a web UI from an agent (codex, Claude) with playwright-cli attached to Chrome for Testing over CDP. Use when you need to open a page, read a screen, click, fill a form, take a screenshot, or verify a deployed UI. Never use Computer Use / screen recording / Accessibility / Chrome extensions.
allowed-tools: Bash(playwright-cli:*), Bash(~/.claude/skills/browser-ops/scripts/cdp-chrome.sh:*)
---

# browser-ops

Rules for looking at or operating a browser. Written so that codex can follow it as well as Claude.

## Hard rules

- **Use `playwright-cli` attached to Chrome for Testing over CDP.** Do not use Computer Use, screen recording (Screenshots), Accessibility, a Chrome extension, or the in-app browser. They need admin rights that this Mac does not grant, and codex has them switched off. Never ask the human to grant them.
- **Never type a password, OTP, or recovery code, and never read or print one.** Logging in is the human's job: start the browser windowed (no `--headless`), tell the human which URL to log in on, and continue once the session exists. The login stays in the profile, so it is needed once per service.
- Do not paste cookies or tokens into chat, logs, PRs, or reports. Pass them through a `chmod 600` file or an environment variable.
- Do not use the human's everyday Chrome or its profile. Copying that profile does not carry logins (the keychain differs) and two instances of one app steal each other's links.
- Do not bring windows to the front: no `page.bringToFront()`, `/json/activate`, `Target.activateTarget`, or `tab-select`. Work in the existing tab, or open a new one with CDP `Target.createTarget` and `background: true`.
- Do not click an irreversible control (submit an order, delete, send) on a shared or production environment without the human's OK.

## Setup (user permission only)

```bash
# starts Chrome for Testing with CDP on 9222 (installs it under ~/.local/share/chrome-for-testing if missing)
~/.claude/skills/browser-ops/scripts/cdp-chrome.sh --install            # windowed: use this when a login is needed
~/.claude/skills/browser-ops/scripts/cdp-chrome.sh --headless           # already logged in: no window
playwright-cli attach --cdp=http://localhost:9222
```

- The browser starts in the background (`open -g`), so a windowed start does not take focus: when a login is needed, tell the human to switch to the Chrome for Testing window.
- `playwright-cli` comes from `npm:@playwright/cli` (mise). If the shim is missing, use `mise x -- playwright-cli ...`.
- Chrome for Testing can also be installed by hand: `npx -y @puppeteer/browsers install chrome@stable --path ~/.local/share/chrome-for-testing`. `npx playwright install chrome-for-testing` works too but puts it in `~/Library/Caches/ms-playwright`; the script looks only under `~/.local/share/chrome-for-testing`.
- Profiles live in `~/.local/share/chrome-cdp/<name>` (`--profile <name>`, default `default`). Use one profile per service family so logins survive. A running browser is not restarted when the mode differs: quit it first (after checking that no other session uses it), then start again.
- Chrome 151+ refuses CDP on its default profile, which is why `--user-data-dir` is always set.
- Extra Chrome flags (a proxy, for example) go through `--chrome-arg --proxy-server=http://host:port`. They apply only when this call starts the browser.
- If another agent already runs CDP on 9222, attach to it instead of starting a second one, or use another port.

## Everyday commands

```bash
playwright-cli goto "https://example.com/path"
playwright-cli snapshot            # accessibility tree; each element gets [ref=e123]
playwright-cli find "text"         # search the snapshot
playwright-cli click e123          # a ref, or visible label text
playwright-cli fill e45 "value"
playwright-cli screenshot --raw
playwright-cli resize 1920 2400
playwright-cli eval "() => document.title"
playwright-cli run-code "async function(page) { /* any Playwright call */ }"
playwright-cli detach
```

- Prefer `snapshot` (text) over screenshots. Take a screenshot only when layout or colour is the question.
- `The browser 'default' is not open` after a long `run-code` or a system sleep: run `attach` again.
- An API call returning 401 mid-session means the login expired. Ask the human to log in again in this browser, then `attach` again.
- On a page attached over CDP, `click` can time out waiting for actionability. Use `eval`/`run-code` with `page.evaluate(() => el.click())`.
- Some buttons that start Firebase reCAPTCHA / SMS auth reject scripted clicks. Automate everything else and ask the human to press only that button.
- Single-page apps may lose their login on a reload (tokens kept in memory). Navigate inside the app instead of reloading.

## Code editors and consoles inside a page

- An ace/Monaco editor does not accept `fill`. Set its value through the editor object (`ace.edit(el).setValue(text, -1)` / `monaco.editor.getModels()[0].setValue(text)`), and enter any separate path or method field with `fill`.
- Elasticsearch-style consoles: `GET` with a request body is normal there. Run the request with the console's own run button (or its keyboard shortcut) after `setValue`.
- Such consoles log the user out after a few hours: if results turn into a login page or 401, ask the human to log in again.

## When something outside the browser is needed

- Pages behind an office proxy or IAP need the proxy / the human's SSO session. Use the proxy the repo's notes name, in the browser or with `curl -x`, and never try to mint tokens around IAP.
- Team-specific setups (test accounts, token injection, preview environments, proxies) belong to the team's context. Read the matching one when it exists (a team context skill, or a `browser-ops-*` skill next to this one), and follow its prohibitions.

## claude-in-chrome

Claude Code's `claude-in-chrome` extension drives the human's own Chrome and is a separate tool for Claude only. codex never uses it. Do not change or depend on it from here.
