#!/usr/bin/env bash
# One Edge Stories release during the website review. The Netlify function is
# bundled from the checkout. Only the static site uses the published revision.
set -euo pipefail

if [[ ${CONTEXT:-} == production || ${BRANCH:-} == main ]]; then
  # Rebuilds and future merges must keep the hold, even if Netlify skips ignore.
  if ! git diff --diff-filter=A --name-only HEAD^1 HEAD -- scripts/release-edge-stories.sh |
      grep -qx 'scripts/release-edge-stories.sh'; then
    echo 'Awaiting app and website screenshot approval'
    exit 1
  fi
elif [[ ${HEAD:-} != codex/edge-stories-broadcast-card && ${BRANCH:-} != codex/edge-stories-broadcast-card ]]; then
  exec npm run build:netlify
fi

web=e92e454d2f3acc88774e6f0e0e291796ce52268c
if ! git cat-file -e "$web^{commit}" 2>/dev/null; then
  git fetch --no-tags --depth=1 origin "$web"
fi
# Dependencies are installed by Netlify from the checkout before this command.
git diff --exit-code "$web" HEAD -- package.json package-lock.json

base=$(mktemp -d)
trap 'rm -rf "$base"' EXIT
git archive "$web" -- content public src scripts supabase/functions/shared index.html \
  netlify.toml package.json package-lock.json postcss.config.js tailwind.config.ts \
  tsconfig.app.json tsconfig.guides.json tsconfig.json tsconfig.node.json vite.config.ts |
  tar -xf - -C "$base"
ln -s "$PWD/node_modules" "$base/node_modules"
(cd "$base" && npm run build:netlify)
cp -R public/story-art "$base/dist/"

# Fail closed if someone published another version while this one was building.
node --input-type=module - "$web" <<'JS'
const res = await fetch('https://api.netlify.com/api/v1/sites/96a6a229-6de2-4e98-8671-2de6e2b0e1af');
if (!res.ok || (await res.json()).published_deploy?.commit_ref !== process.argv[2]) {
  throw new Error('Cannot confirm the pinned WagerProof production revision. Check the live deploy before retrying.');
}
JS
test ! -e dist || { echo 'Expected a clean build directory'; exit 1; }
mv "$base/dist" dist
