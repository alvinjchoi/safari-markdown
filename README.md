# Safari Markdown

A Safari Web Extension (plus macOS host app) that renders Markdown as clean HTML in Safari, including local `file://` Markdown files.

## What it does

- Renders Markdown with GFM support
- Fixes common UTF/mojibake issues (`Â·`, `â—`, etc.)
- Adds a toolbar action fallback for local files when auto-render doesn't inject
- Keeps styling scoped to rendered Markdown pages only

## Why ship releases

Most people using this app do not want to install Xcode, set signing, and build from source.

Shipping notarized GitHub releases means:

- users can install in 30 seconds
- Gatekeeper trust is preserved (signed + notarized app)
- maintainers keep source clean while distributing binaries via Releases, not git history

## Requirements

- macOS 14+
- Safari

## Install

### From GitHub Releases (recommended)

Download the latest zip from Releases, unzip, then open `Safari Markdown.app`.

### From source

```bash
open "Safari Markdown/Safari Markdown.xcodeproj"
```

In Xcode:

1. Select scheme `Safari Markdown (macOS)`
2. Build and run once
3. Enable extension in Safari settings

## First run

In Safari:

1. `Safari -> Settings -> Extensions`
2. Enable `Safari Markdown`
3. Set Website Access to `All Websites`
4. Allow local file access when prompted

## Usage

### Auto-render

Open URLs ending in:

- `.md`
- `.markdown`
- `.mdown`
- `.mkd`
- `.mkdn`

### Local file fallback (`file://`)

If a local file isn't rendered automatically, click the Safari Markdown toolbar button once.

### Optional localhost helper

```bash
./scripts/open-md-in-safari.sh "/absolute/path/to/file.md"
```

## Releases

- Release process and signing checklist: `docs/RELEASING.md`
- Local release script: `scripts/release-macos-local.sh`

## Open-source defaults (important)

This repo intentionally avoids hardcoding Apple team/account details.

Before your own release, set your bundle IDs:

```bash
./scripts/set-bundle-id.sh com.yourorg.safarimarkdown
```

Then sign with your own Apple Developer credentials through local env vars or GitHub Actions secrets.

## Security / account safety

- No Apple account passwords, app-specific passwords, or certificates are committed
- Team-specific signing should be configured per maintainer machine/CI secrets
- Release zips should be uploaded to GitHub Releases, not committed to source control

## License

MIT
