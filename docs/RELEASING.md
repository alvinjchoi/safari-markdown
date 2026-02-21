# Releasing Safari Markdown

This guide assumes you are publishing your own fork/build.

## 1) Configure bundle IDs (first time)

Use your own base ID (do not use someone else's org ID):

```bash
./scripts/set-bundle-id.sh com.yourorg.safarimarkdown
```

This sets:

- App bundle ID: `com.yourorg.safarimarkdown`
- Extension bundle ID: `com.yourorg.safarimarkdown.extension`

## 2) Prerequisites

- Apple Developer Program membership
- `Developer ID Application` certificate in your keychain
- Matching App IDs in Apple Developer portal (for app + extension)
- Matching Developer ID provisioning profiles

## 3) Local release (recommended first)

Set env vars:

```bash
export DEVELOPER_ID_APPLICATION="Developer ID Application: YOUR NAME (TEAMID)"
export APPLE_ID="you@example.com"
export APPLE_APP_SPECIFIC_PASSWORD="xxxx-xxxx-xxxx-xxxx"
export APPLE_TEAM_ID="YOURTEAMID"
```

Build, notarize, staple, package:

```bash
./scripts/release-macos-local.sh 1.0.0
```

Output:

- `build/Safari-Markdown-1.0.0-macOS.zip`

Verify notarization:

```bash
spctl -a -vv "build/export/Safari Markdown.app"
```

## 4) Optional CI release

You can add your own GitHub Actions workflow for release automation.

Typical required secrets:

- `MACOS_CERT_P12_BASE64`
- `MACOS_CERT_PASSWORD`
- `KEYCHAIN_PASSWORD`
- `DEVELOPER_ID_APPLICATION`
- `APPLE_ID`
- `APPLE_APP_SPECIFIC_PASSWORD`
- `APPLE_TEAM_ID`

## 5) Security checklist before publishing

- Confirm no private team/account details are hardcoded in source
- Confirm no `.p12`, `.mobileprovision`, or credentials are tracked
- Confirm release zips are attached to GitHub Releases (not committed to the repo)
