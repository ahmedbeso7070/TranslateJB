# TranslateJB (JB Translator)

iOS app (Theos, roothide/rootless) that translates jailbreak files from Chinese to English or Arabic:
plist, strings, deb, ipa, dylib / Mach-O, scripts. It can also generate a runtime-translation tweak
for an ipa / deb / dylib (`Hook/` builds the generic `TJHook.dylib`).

Translation engines (automatic fallback when a daily limit is reached): MyMemory, Google, Google 2.

## Build

On Github Actions : build


On a device or Mac with the roothide fork of Theos:

    make package FINALPACKAGE=1

GitHub Actions (`.github/workflows/build.yml`) builds the `.deb` on every push; download it from the
run's *Artifacts*. Pushing a tag such as `v0.1.0` also attaches it to a GitHub Release.
