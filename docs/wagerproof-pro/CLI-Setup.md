# WagerProof store CLI setup on a second computer

Use this before the [launch brief](Claude-Pro-Launch.md). These instructions assume macOS with Homebrew, Python 3 and Node.js/npm. The store APIs also work from other platforms with the corresponding CLI installation. Local iOS builds require a Mac with Xcode. The first checks below only read store data.

## What the owner supplies

1. **Apple** — Use a dedicated App Store Connect API key with App Manager permissions. Prefer an individual key for a user restricted to WagerProof. Supply its private `.p8` file and Key ID. For a team API key also supply the Issuer ID. A team key spans all apps in the team. An Apple Team ID or an APNs key won't substitute. Get team keys from [App Store Connect → Users and Access → Integrations](https://appstoreconnect.apple.com/access/integrations/api) and individual keys from the user's profile. [Apple's key guide](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api) explains the one-time download.
2. **Google** — Enable the [Google Play Android Developer API](https://console.cloud.google.com/apis/library/androidpublisher.googleapis.com) in the relevant Cloud project. Use a dedicated [service account](https://console.cloud.google.com/iam-admin/serviceaccounts) and invite its email in [Play Console → Users and permissions](https://play.google.com/console/). Restrict app access to WagerProof (`com.wagerproof.mobile`). Grant View app information and Manage store presence for catalog work. Add Release apps to testing tracks and Release to production, exclude devices, and use Play App Signing for direct releases. Only add financial or order-management rights if the actual purchase API work requires them. [Google API setup](https://developers.google.com/android-publisher/getting_started) · [Play permissions](https://support.google.com/googleplay/android-developer/answer/9844686?hl=en)
3. **Credentials** — Use approved keyless Google authentication where available. Otherwise provide a dedicated service-account JSON private key. Firebase's `google-services.json` cannot authorize Play publishing. Keep both private keys out of chat, Git, this handoff and terminal output. Transfer through an approved secure vault. Use a trusted machine, restricted OS account and private files. Give Claude paths to the files and the non-secret IDs. Keep the original credentials for CI, RevenueCat and other machines separate.
4. **Deployment** — Sign into GitHub on the new machine with repository and Actions access to `emets393/new-wagerproof`. Verify Xcode Cloud workflow access and signing independently. RevenueCat project access is separate from either store. Use the existing project and a scoped credential or authenticated dashboard session authorized for its products, offerings and targeting.

## Set up the tools

Install the community [ASC CLI](https://github.com/rorkai/App-Store-Connect-CLI) and [GPC CLI](https://yasserstudio.github.io/gpc/guide/installation). Run these on the new Mac, then put the files in the directory shown. The filenames below are local examples.

```sh
brew install asc gh
npm install -g @gpc-cli/cli
install -d -m 700 "$HOME/.config/wagerproof"
```

After saving the two keys as `asc.p8` and `play.json`, run the following. For an Apple team key replace `--key-type individual` with `--issuer-id "YOUR_ISSUER_ID"`. Replace the Key ID placeholder for either key type. Keep using the named profile so a different Apple team cannot be selected accidentally.

```sh
KEYS="$HOME/.config/wagerproof"
chmod 600 "$KEYS/asc.p8" "$KEYS/play.json"
asc auth login --name WagerProof --key-id "YOUR_KEY_ID" \
  --key-type individual --private-key "$KEYS/asc.p8"
asc --profile WagerProof apps list --output json | \
  python3 -c 'import sys,json; print([(a["id"],a["attributes"]["bundleId"]) for a in json.load(sys.stdin)["data"] if a["id"]=="6757089957"])'
gpc auth login --service-account "$KEYS/play.json"
gpc subscriptions list --app com.wagerproof.mobile
gh auth login
gh repo view emets393/new-wagerproof --json nameWithOwner
```

If using [GPC with Application Default Credentials](https://yasserstudio.github.io/gpc/guide/authentication), skip the JSON file, only chmod the Apple key, and use `gpc auth login --adc` with correctly scoped credentials. Skip GitHub login if already authenticated. Check the Apple ID and bundle ID match and confirm the expected Play catalog. An empty filtered Apple result needs investigation, including pagination. A successful read does not prove publishing access. Avoid printing tokens, file contents or customer data.

## Android deployment dependency

The [Android release workflow](../../.github/workflows/android-release.yml) signs in GitHub Actions. Check the repository secret names against the workflow before dispatch, including `GOOGLE_SERVICES_JSON_BASE64` for Firebase and the five publishing and signing entries below. A trusted owner should provision any missing secrets in [the repository’s Actions settings](https://github.com/emets393/new-wagerproof/settings/secrets/actions) or through [secure GitHub CLI input](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/use-secrets).

- `PLAY_SERVICE_ACCOUNT_JSON` — raw JSON for a CI publisher with the intended track access.
- `WAGERPROOF_RELEASE_KEYSTORE_BASE64` — base64 of the existing [Android upload keystore](https://developer.android.com/studio/publish/app-signing). Verify its certificate against the upload certificate in Play Console.
- `WAGERPROOF_RELEASE_STORE_PASSWORD`
- `WAGERPROOF_RELEASE_KEY_ALIAS`
- `WAGERPROOF_RELEASE_KEY_PASSWORD`

The second computer does not need the upload keystore for Play catalog changes or CI signing. Do not generate an arbitrary replacement. If the upload key is lost, coordinate an official upload key reset separately.

## Paste into Claude Code on the other machine

> Read `docs/wagerproof-pro/CLI-Setup.md` and `docs/wagerproof-pro/Claude-Pro-Launch.md`. Use the local checkout of emets393/new-wagerproof and the named WagerProof ASC profile. Check access to Apple app 6757089957 and Play package com.wagerproof.mobile first. Use only credential paths and never display secrets. Check the required Actions secret names and Xcode Cloud permissions. Report missing access precisely. Follow the launch brief for the authorized release work, preserving current subscriber access. If the specified simulator is unavailable on this Mac, do not create a new one. Continue all independent store and CI work.
