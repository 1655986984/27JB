# 27JB

Builds [34306/jinsb](https://github.com/34306/jinsb) 2.4.0 with the **AppDowngrade**
tweak built in (downgrade an App Store app to an older version from the Tweaks tab).

Pushing to `main` runs GitHub Actions on macOS: it downloads the pinned jinsb
source, overlays `overlay/` and `tweak_sources/AppDowngrade/`, compiles the tweak
with Theos/Logos, builds an unsigned arm64e app with Xcode, and publishes the IPA
as a release asset.

Sign the IPA with a tool that keeps arm64e. Do not use LiveContainer.
