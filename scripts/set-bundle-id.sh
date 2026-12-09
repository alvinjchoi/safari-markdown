#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 com.example.safarimarkdown" >&2
  exit 1
fi

BASE_ID="$1"
if [[ ! "$BASE_ID" =~ ^[A-Za-z0-9.-]+$ ]]; then
  echo "Invalid bundle identifier base: $BASE_ID" >&2
  exit 1
fi

PBX="Safari Markdown/Safari Markdown.xcodeproj/project.pbxproj"
SWIFT="Safari Markdown/Shared (App)/ViewController.swift"

# Explicit target-level replacements to avoid accidental drift.
/usr/bin/perl -0pi -e "s/PRODUCT_BUNDLE_IDENTIFIER = \"?[A-Za-z0-9.-]+\"?;\\n(\\s*)PRODUCT_NAME = \"Safari Markdown Extension\";/PRODUCT_BUNDLE_IDENTIFIER = $BASE_ID.extension;\\n\$1PRODUCT_NAME = \"Safari Markdown Extension\";/g" "$PBX"
/usr/bin/perl -0pi -e "s/PRODUCT_BUNDLE_IDENTIFIER = \"?[A-Za-z0-9.-]+\"?;\\n(\\s*)PRODUCT_NAME = \"Safari Markdown\";/PRODUCT_BUNDLE_IDENTIFIER = $BASE_ID;\\n\$1PRODUCT_NAME = \"Safari Markdown\";/g" "$PBX"
/usr/bin/perl -pi -e "s/let fallbackExtensionBundleIdentifier = \"[^\"]+\";?/let fallbackExtensionBundleIdentifier = \"$BASE_ID.extension\";/" "$SWIFT"

echo "Updated bundle identifiers to:"
echo "  App: $BASE_ID"
echo "  Extension: $BASE_ID.extension"
