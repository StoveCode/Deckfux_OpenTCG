# Deckfux

*Scanner and collection app for Magic: The Gathering and Yu-Gi-Oh! (iOS and Android, Flutter).*
[Deutsche Fassung: README.de.md](README.de.md)

Deckfux recognises cards with the phone camera, keeps your collection with
Cardmarket prices, builds decks with format checks and tracks what you buy and
sell. It runs without its own server and without paid services: all data lives
on the device, card data and prices are downloaded from public sources.

The app's interface is German.

## Features

- **Scan:** hold a card in the frame. German and English cards, Magic and
  Yu-Gi-Oh. Auto zoom, focus, brightness and readability tuning for the small
  print code. A card that is recognised for sure goes straight into the
  library; otherwise the app asks for the version. Manual search with typo
  tolerance.
- **Library:** quantity, condition, language, foil, purchase price, rarity
  (Yu-Gi-Oh, set by hand), trend price and total value. Card view with image,
  card text (German or English), every version expandable for editing. Search
  in German and English, list or album, copy as text, paste a list, share the
  collection as a read-only HTML file.
- **Decks:** formats for Magic (Standard … EDH, Brawl, Limited) and Yu-Gi-Oh
  (Advanced, Traditional, Speed Duel, GOAT, Edison) with rule hints; EDH with
  commander, colour identity and the Commander Brackets (Game Changers, mass
  land denial, extra turns, two-card combos). Ownership per card, proxies, copy
  wants for Cardmarket.
- **Trade:** sales and purchases with status, multi-select, wants list.
- **Cardmarket:** embedded website with your own account.
- **Scan tower:** a 3D-printable stand for scanning (Settings, *Scan-Halter*),
  for private use only, see below.

## Build

Requirements: Flutter 3.38 or newer, Xcode for iOS, Android SDK for Android.

    flutter pub get
    flutter test
    flutter build apk --release --target-platform android-arm64
    flutter build ios --release

The Android release build is signed with the debug key unless you create
`android/key.properties` (never commit it):

    storeFile=/path/to/release.jks
    storePassword=...
    keyAlias=...
    keyPassword=...

For iOS, open `ios/Runner.xcworkspace` in Xcode and choose your own team for
signing.

On first start the app offers to download the card data (Magic about 81 MB,
German Magic names about 408 MB, Yu-Gi-Oh about 4 MB, German Yu-Gi-Oh about
25 MB). Without them it searches online.

## Installing and updates

Android: download the APK from the
[latest release](https://github.com/StoveCode/CrdCollector/releases/latest)
and open it on the phone. Once a day Deckfux checks the releases of this
repository; when a newer version exists, it says so and offers the APK
(Settings, *Über Deckfux*, can be turned off). Updates install over the old
version and keep your data, because every release is signed with the same key.

iOS: there is no App Store version. Build it yourself with Xcode as described
above.

How a release is made: [RELEASING.md](RELEASING.md) (German).

## Data sources and terms

Deckfux bundles no card data. It downloads them at runtime from:

| Source | Used for | Terms |
| --- | --- | --- |
| [Scryfall](https://scryfall.com/docs/api) | Magic cards, images, formats, Game Changers | Free API; no paywall, add value, do not imply endorsement, keep artist and copyright visible on images, respect rate limits |
| [YGOPRODeck](https://ygoprodeck.com/api-guide/) | Yu-Gi-Oh cards, images, ban list, card text | Rate limit 20 requests/s; download data and images once and store them locally (the app caches every image on the device) |
| [yaml-yugi](https://github.com/DawnbrandBots/yaml-yugi) (DawnbrandBots) | German Yu-Gi-Oh names, prints and rarities | AGPL-3.0 |
| [Cardmarket](https://www.cardmarket.com) | Public price guide and product catalogue files, embedded website | Cardmarket's terms of service; Deckfux does not buy or sell on its own |
| [Commander Spellbook](https://commanderspellbook.com) | Combos, mass land denial, extra turns for EDH brackets | Public API, MIT-licensed code |
| [Wizards of the Coast](https://magic.wizards.com/en/formats/commander) | Commander Bracket rules (text summarised) | — |

Card names, card text and card images are © Wizards of the Coast (Magic: The
Gathering) and © Konami (Yu-Gi-Oh!). Deckfux is unofficial fan content and is
not approved or endorsed by Wizards of the Coast, Konami, Cardmarket, Scryfall,
YGOPRODeck or Commander Spellbook. Magic: The Gathering is a trademark of
Wizards of the Coast LLC; Yu-Gi-Oh! is a trademark of Konami.

Font: [Zilla Slab](https://fonts.google.com/specimen/Zilla+Slab), SIL Open Font
License (`assets/fonts/OFL.txt`). Text recognition: Google ML Kit (on-device).

## Privacy

See [PRIVACY.md](PRIVACY.md). In short: no account, no analytics, no server of
its own. Camera images are processed on the device.

## Scan tower

`assets/downloads/scanturm_v3.zip` contains STL files, fit tests, the OpenSCAD
source and instructions (German) for a printable scanning stand. It is our own
design; only the principle resembles the *Card Slinger 3.0*, whose author
states "patent pending". **For private, non-commercial use only.** The model
has been checked in the slicer but not yet printed.

## License

The code is licensed under the [Apache License 2.0](LICENSE), see also
[NOTICE](NOTICE). The scan tower files are licensed separately under
CC BY-NC-SA 4.0 (private, non-commercial use only), see
[THIRD_PARTY.md](THIRD_PARTY.md). Card data are not part of this repository
and keep the terms of their sources.
