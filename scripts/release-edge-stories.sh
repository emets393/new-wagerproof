#!/usr/bin/env bash
# One Edge Stories release during the website review. The Netlify function is
# bundled from the checkout. Only the static site uses the published revision.
#
# Each release is a one-shot. To ship a newer story page, in ONE commit set:
#   reviewed = the main commit this release commit will sit directly on top of
#   live     = the commit production is published from right now
#              (published_deploy.commit_ref on the Netlify site)
# `web` (the static site) only changes when the full website is approved.
set -euo pipefail

if [[ ${CONTEXT:-} == production || ${BRANCH:-} == main ]]; then
  # Only the release commit directly following the reviewed renderer may publish.
  # Keep subsequent merges on hold even when Netlify bypasses the ignore command.
  # 2027-01-02 release: signals shown once, win-rate headlines, picks above the article (#297, #299).
  reviewed=d4efbe376e1898c279986e4998eecce2d84ce964
  if [[ $(git rev-parse HEAD^1) != "$reviewed" ]]; then
    echo 'Awaiting app and website screenshot approval'
    exit 1
  fi
elif [[ ${HEAD:-} != codex/edge-stories-netlify-output && ${BRANCH:-} != codex/edge-stories-netlify-output ]]; then
  exec npm run build:netlify
fi

web=e92e454d2f3acc88774e6f0e0e291796ce52268c
# What production is published from today: the first Stories release (#295).
live=f46cfcff266dd637615f3439f394d1737e98f7b4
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
node --input-type=module - "$live" <<'JS'
const res = await fetch('https://api.netlify.com/api/v1/sites/96a6a229-6de2-4e98-8671-2de6e2b0e1af');
if (!res.ok || (await res.json()).published_deploy?.commit_ref !== process.argv[2]) {
  throw new Error('Cannot confirm the pinned WagerProof production revision. Check the live deploy before retrying.');
}
JS
# Netlify can create the publish directory before running the build command.
# Swap it out so the new site never inherits stale files or nests dist/dist.
if [[ ${NETLIFY:-} == true && -d dist && ! -L dist ]]; then
  mv dist "$base/previous-dist"
fi
[[ ! -e dist && ! -L dist ]] || { echo 'Expected a clean build directory'; exit 1; }
mv "$base/dist" dist
