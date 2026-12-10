# Safari Markdown

A Safari Web Extension (plus macOS host app) that renders Markdown as clean HTML in Safari, including local `file://` Markdown files.

## What it does

- Renders Markdown with GFM support
- Fixes common UTF/mojibake issues (`Â·`, `â—`, etc.)
- Renders a local Markdown file as soon as Safari opens it, while the app is running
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

### From source

Version 1.1.0 is this source tree. Build it in Xcode. A downloaded copy of v1.0.0 is still the only app zip, and that zip still needs the toolbar button for a local file.

```bash
open "Safari Markdown/Safari Markdown.xcodeproj"
```

In Xcode:

1. Select scheme `Safari Markdown (macOS)`
2. Build and run once
3. Enable extension in Safari settings
4. Leave the app running

### From GitHub Releases

Download v1.0.0 from Releases, unzip, then open `Safari Markdown.app`.

## First run

In Safari:

1. `Safari -> Settings -> Extensions`
2. Enable `Safari Markdown`
3. Set Website Access to `All Websites`
4. Allow local file access when prompted

## Usage

### Local files

Leave Safari Markdown running. Drop a Markdown file onto Safari, or open one in Safari. The page renders on its own. The first time, macOS asks to let Safari Markdown control Safari. Allow that.

The toolbar button still renders a file that is already open.

### Web pages

Open URLs ending in:

- `.md`
- `.markdown`
- `.mdown`
- `.mkd`
- `.mkdn`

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
