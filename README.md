<p align="right"><b>English</b> · <a href="README.de.md">Deutsch</a></p>

<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Deckfux app icon">
</p>

<h1 align="center">Deckfux</h1>

<p align="center">
  <b>Scanner and collection app for Magic: The Gathering and Yu-Gi-Oh!</b><br>
  Scan cards with your phone, keep your collection with Cardmarket prices, build decks, track trades.<br>
  No account, no ads, no subscription, no server of its own.
</p>

<p align="center">
  <a href="https://github.com/StoveCode/Deckfux_OpenTCG/releases/latest"><img src="https://img.shields.io/github/v/release/StoveCode/Deckfux_OpenTCG?label=release&color=0E5A49" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/platform-Android%20%7C%20iOS-4E5A55" alt="Android and iOS">
  <img src="https://img.shields.io/badge/Flutter-3.38-02569B?logo=flutter&logoColor=white" alt="Flutter 3.38">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-0E5A49" alt="PolyForm Noncommercial 1.0.0"></a>
  <a href="https://ko-fi.com/stovecode"><img src="https://img.shields.io/badge/Ko--fi-buy%20me%20a%20coffee-FF5E5B?logo=ko-fi&logoColor=white" alt="Ko-fi"></a>
</p>

<p align="center">
  <a href="https://github.com/StoveCode/Deckfux_OpenTCG/releases/latest"><b>Download for Android</b></a>
  &nbsp;·&nbsp; <a href="#features">Features</a>
  &nbsp;·&nbsp; <a href="#installing-and-updates">Install</a>
  &nbsp;·&nbsp; <a href="#support">Support</a>
  &nbsp;·&nbsp; <a href="README.de.md">Deutsch</a>
</p>

<p align="center">
  <img src="docs/screenshots/en/ios/bibliothek.jpg" width="200" alt="Library with collection value">
  <img src="docs/screenshots/en/ios/karte.jpg" width="200" alt="Card view with card text and versions">
  <img src="docs/screenshots/en/ios/decks.jpg" width="200" alt="Decks with value and ownership">
  <img src="docs/screenshots/en/ios/edh.jpg" width="200" alt="EDH deck with commander and bracket">
</p>

> The app speaks English or German: you choose on first start and can switch any time in Settings.
> Magic and Yu-Gi-Oh cards in German and English; card names and texts stay in the card's language.
> You also choose your games on first start: Magic, Yu-Gi-Oh or both. The app then shows only what belongs to them;
> cards and decks of a deselected game are hidden, not deleted.

## Features

### Scan

Hold a card in the frame. Deckfux reads name, set number and print code
on the device (Google ML Kit), compares the artwork and looks the card up. A
card that is recognised for sure goes straight into the library; otherwise the
app asks which version it is. Auto zoom, focus, brightness and readability
tuning help with the tiny print code. Since 1.20.1 misread titles and
look-alike print codes (RAOS and RA05) count together, so the scanner decides
sooner, and it never waits longer than about six and a half seconds. Since
1.21.2 a recognised card plus a recognised print means sure: a half-read or
misread print code or collector number is matched loosely against the prints
of the recognised card ("RA-O5" is enough for Yu-Gi-Oh when the card is in
that set; the same card more than once in a set counts like a rarity;
"69/244" finds 169/244 for Magic). When the app asks, the best fitting print
is at the top and preselected. Since 1.21.3 a misread title also finds the
card when words run together ("DOGMATIKALEURDELIS"), and "1st Edition" next
to the passcode no longer counts as a piece of the print code. *Auto*
recognises the game from the card text (bracketed type line, monster and
summon wording for Yu-Gi-Oh; creature, library, battlefield, mana for Magic)
or else from the title, and then reads and searches like the fixed mode. A
title whose first letters were lost still finds the card, for confirmation.
Since 1.21.5 the scanner finds a card whose title and passcode it cannot read
by its artwork: every card artwork has a short checksum (image hash, pHash with
256 bits), and the app downloads the files for this from GitHub (Yu-Gi-Oh about
0.5 MB, Magic about 2.6 MB). A card found this way always comes as a question.
Since 1.21.6 what was read from a card just added no longer carries over to
the next one (scanning a stack without an empty frame in between), a card
that was discarded is read again right away, and the image hash also counts
as the second proof when only an identifier was read. A Yu-Gi-Oh card that
Cardmarket does not list yet is added anyway and gets its product later.
Since 1.22.2 the card text read also counts as the second proof for Yu-Gi-Oh,
for example when the title is unreadable and only the set code leads to a
card. For this the app stores the card texts in English (YGOPRODeck) and,
with the German data, in German (yaml-yugi), about 10 MB together. If a card
lies in the frame for 6.5 s without being found, the scanner searches with
what it has read so far and shows the suggestions; "Not recognized" with
"Manual" only comes after 30 s. For Magic with a German title the prints that
exist in German come first and the others are folded away, and a misread
copyright line ("CI993-2010") counts as the year. "No questions" (double check
mark in the scanner, or Settings, Scan; off by default) also adds a card that
was not recognised with confidence right away, the most likely one; the
confirmation says "Not certain, please check" and the entry stays "Check
version". Since 1.23.1 the scanner also reads the set line of newer Magic
cards when text recognition drops the small dot ("FRC DE", "FRC e DE") or
attaches the artist's name, and a set code counts after a single frame when
it leads to exactly one print together with the number and the title
(White Sun's Twilight carries number 38 in both ONE and FRC). Tokens are
recognised by the T before the number ("T 0011 · FRA"): in the data they
belong to the token set (TFRA), not to the card FRA 11. English tokens are
certain via set, number and name. Scryfall lists no German token names; a
German token counts as certain when set and number are readable and the
artwork in the picture matches, otherwise the scanner asks.
The scan log shows the time per frame and when the game was recognised. Manual
search forgives typos. While the scanner is open, the screen does not lock by
itself.

A small indicator in the camera image says where scanned cards go: into the
library, straight into a folder, or into a deck (main deck or sideboard; for
Yu-Gi-Oh the card itself decides between Main and Extra Deck). Every scanned
card lands in the library. In a deck it first fills what the list still lacks;
otherwise it is added: tick off a finished list or build a deck from a pile.
Since 1.29.2 this holds for the whole deck: if the card is missing in the Extra
Deck while the switch is set to *Side*, the scan fills the Extra Deck instead of
adding the card a second time to the Side Deck, and the feedback reads *Was
missing in … · now owned*. Since 1.29.3 the line at the bottom of the scanner
then counts the whole deck (*Red Rockket · 69 of 70 owned*), and a tap on it
opens exactly that deck. Since 1.29.6 the feedback for a card listed more than
once says how many are owned now (*Was missing in Red Rockket · now 2 of 3
owned*), and the bottom line always names the deck section.
With a deck as the target, the switch *Main | Side* sits next to it since
1.27.0: one tap, and the next cards go into the Side Deck (the sideboard for
Magic) instead of the Main Deck.
If Yu-Gi-Oh is your only game, the switch *Ask for rarity* sits right at the
top of the scanner; if Magic is your only game, *Ask for foil* sits there.
With it, the scanner asks "regular or foil?" for Magic cards that exist in
both. Cards that only exist in foil are always added as foil.

Since 1.28.0 there is *Scan only*: the switch at the top of the *Scan to*
sheet (tap the indicator in the camera image) and in the settings under
*Scan*, off by default. With it, no scanned card goes into the library. With a
deck as the target it still goes into the deck: scan in a deck list, even with
cards you do not own. Without a deck the scanner only shows the card, with
image, print and prices; a tap shows all prices and the card text, the plus
adds it after all. The same applies on the *Several cards per photo* page.

Since 1.29.0 there is *Save battery*, off by default: the switch sits at the
top of the settings under *Scan* and, since 1.29.1, right in the scanner in
the camera field (icon at the top right of the camera image). With it the scanner reads the first frames of a card as quickly as
usual and less often after that (five times a second; three times while the
card just added is still lying there), the camera delivers 15 instead of 30
frames a second, and after about 45 seconds without a card it rests: the phone
may lock itself again, a tap wakes the camera. In a test run with 54 cards the
scanner needed half as many text recognition calls, with the same results and
the same time to the card. 4K is not available while *Save battery* is on.

Since 1.21.3 *Several cards per photo* starts switched off: it makes more
mistakes than the single scan, which is just as fast. Turn it on in the
settings under Scan. *Multiple* in the camera image takes one photo of several cards, ideally up to
nine side by side, from at least 25 cm. Zoom, flashlight and tap to focus work
there as in the scanner. Since 1.20.0 the page takes the photo by itself as soon
as the image is steady (a ring around the shutter shows how long it still
needs), and only again once a different page is in view. If a photo still shows
the same cards as the one before, they are not ticked (*Tick anyway* brings the
ticks back). With autofocus two more photos follow, focused at the top and the
bottom (focus series): a binder page rarely lies completely flat, and from
25 cm the sharpness only reaches a few centimetres in depth. The two are only
read for cards still open after the first photo, and only count if the print
in them is proven and clearly belongs to one card. The settings icon next to the
flashlight opens the same panel as in the scanner: zoom, autofocus, brightness
(automatic or manual), focus series, shoot by itself and full resolution, all
also under Settings, Scan. On an iPhone 14 Pro or later the page is photographed
at the full resolution of 48 MP by default: the small set code is then twice
as large in the photo and the version is recognised more often. Since 1.16.2
the iPhone merges several frames for the photo (less noise, sharper small
print); hold the phone still for a moment when taking it. They then appear in a list: cards recognised for sure are
ticked, the others ask for their version. Prints from sets already settled on
the page come first, then sets you already have cards from in the library
(this only orders the list, you still choose). The app reads the set code (for
Magic the collector number and set at the bottom left) from the one photo, card
by card from an enlarged crop. If cards stay open because several prints are
possible or the print is not confirmed yet, the camera turns on again afterwards
(since 1.17.0 for Yu-Gi-Oh, since 1.18.0 for Magic too, *panning*): move slowly
over the cards marked yellow, from the distance the hint names (about 25 cm on an
iPhone; closer, the main camera does not focus), and the app reads set code or
number along the way. Since 1.20.0 panning focuses by itself, on an iPhone on
the print of the card in the middle, reads the sharpest of several frames in a
row and adjusts the brightness like the scanner; tapping focuses there. A card is only ticked
when its print was read and it is clear which card on the page it was. If the
same card is on the page more than once, since 1.20.0 each print read accounts
for one copy: two codes in the same frame or two different prints account for
two. The app tells which copy was in view by the neighbouring cards (say the
card to its left). Whatever is not proven that way only moves to the top of the
choice. A title whose start is hidden under the sleeve ("KORD COOLIA") counts
together with the set code if no other card in the set has that name. On
Pendulum cards the app reads the code at the bottom left, in the line with ATK
and DEF. Panning ends by itself when nothing is open any more or no code
has been read for a minute, or with the cross. If that does not give the code
either, the sheet of an open card offers *Photograph the set code up close*
(for Magic *Photograph the number up close*, since 1.18.0) as a fallback:
the code is compared with the card's prints and picks the version; if it
matches none, the card is looked up again with the code (also for *Not sure*
and *Not recognized*). For Magic, a number alone only picks a print when
exactly one print of the card carries it. The menu of a ticked card offers
*Choose rarity* for Yu-Gi-Oh and *Choose foil or non-foil* for Magic. The ticked cards go into the library
only with *Save & next* or *Done*; with *Save & next* the page stays open, so a
binder can be worked through page by page. *Retry* takes the photo again
without saving, back cancels. A card whose title cannot be read
(gold foil, for instance) stays in the list as an unknown card to search for.
If the scanner is set to one
game and a card of the other one is in the frame, the app offers to switch.
The photo page finds each card by its outline and straightens it before
reading, so a photo taken at an angle, turned cards and a whole binder page
work too. The target (library, folder or deck) can be chosen right on that
page, so a binder page goes straight into a folder. Since 1.20.1 the modes
Auto, Magic and Yu-Gi-Oh sit there too, as in the scanner (only when both games
are on); a deck as target sets its game.

<p align="center">
  <img src="docs/screenshots/en/ios/scan-auswahl.jpg" width="200" alt="Choosing the version after a scan">
  <img src="docs/screenshots/en/ios/scan-ziel.jpg" width="200" alt="Choosing where scanned cards go: library, folder or deck">
  <img src="docs/screenshots/en/ios/scan-mehrere.jpg" width="200" alt="One photo of several cards: added and open cards in a list">
  <img src="docs/screenshots/en/ios/suche.jpg" width="200" alt="Manual search with suggestions">
</p>

### Library

Quantity, condition, language, foil, purchase price, rarity (Yu-Gi-Oh), trend
price and total value. Since 1.22.0 copies can be marked as proxies (switch in
the card sheet, with a count when there are several): proxies cannot be
planned for sale, do not count towards the value and cover the card in a deck
as owned ("· 1 proxy"); sharing and CSV export leave them out, the backup
keeps them. Since 1.22.1 deck and library work as one: "Play as proxy" on a
deck line marks the copy in the library (the app asks which one when there
are several), and the card sheet lists the decks the card is in, since 1.29.2 with the number of copies there (*In deck: 1× …*); *Remove from library* now asks first, like the multi-selection. Since 1.29.3 the sheet also says how many copies are planned for sale, the album shows the value of one copy under each card (a range such as *€13.22–39.83* for several prints), a deck line says when a missing card is already among your purchases (*missing · in purchases*), *Remove from deck* can be undone, and the selling suggestions are ordered by the row total. Since 1.29.4 a planned sale shows today's trend beside the entered price when the two differ, *Delete* in a sale's sheet asks first, a sale planned from the library never holds more cards than the library has and goes with the card when it leaves the library, *Plan to sell* asks how many when an entry has several copies, and for a shared collection *Only what is new* recognizes a card whose print or rarity was corrected in the meantime instead of adding it twice. Since 1.29.6 the library search also finds a card by its print code (Yu-Gi-Oh) or set code and number (Magic), and the header says how many cards still have no price. Since 1.29.7 the header names the proxies on a line of their own, so the title of a filter (*Value of cards shown*) is no longer cut off on the iPhone; inside a chosen folder the rows no longer repeat its name; the Value page and the Export sheet say that proxies are not counted; and when a Yu-Gi-Oh print is in the library in two Cardmarket versions, the card sheet names the version on each row (*Version 1 of 2*) and counts both. A Yu-Gi-Oh card that exists in only one rarity in its
set gets that rarity right away; otherwise you set it by hand or when
scanning. With several copies of the same print, the *Rarity* row asks since
1.27.0 how many of them the choice applies to; the others stay as they are,
say two as Ultra Rare and one as Secret Rare. Cardmarket lists each rarity as its own product but does not say
which is which in its files. So the price is that of your rarity once the
version is known: when you open a version in the Cardmarket tab, Deckfux reads
the rarity from the page address, or you assign the version yourself under
*Cardmarket version*. Since 1.21.4 Deckfux also opens the pages of these
versions once, invisibly in the background, when a copy gets a rarity; if
Cardmarket shows its browser check there, it waits until you have opened the
Cardmarket tab again. Until then the cheapest version counts. The card view shows the image, the card
text in German or English and every version you own, each one expandable for
editing. Search in German and English, list or album, share the collection
as a read-only HTML file with card images (all of it, one game or single
folders); Deckfux opens such a file straight from Files, WhatsApp or Mail.

Import and export sit behind two menu entries. Import: paste a card list,
open a CSV file from ManaBox, Dragon Shield or Delver Lens, or open a
collection shared from Deckfux. For CSV, folders,
condition, language and foil come along, and you see what the file holds
before anything is added. Since 1.29.5 a pasted list also shows first what
was not found, a set in brackets ("1 Plains (ZEN)") fixes the print, and
both can be taken back with "Undo". Export: copy as text in three formats, or write a
CSV file for ManaBox or Dragon Shield. The columns follow ManaBox's own guide
and open-source readers of the other two apps; they have not been checked
against files exported by the apps themselves.

Folders say where a card is kept, such as a box or a binder: move single
copies or everything shown at once, then filter by folder. One filter sheet
holds the rest: value (say, everything from €10 up), set, rarity, condition,
language and foil. Since 1.29.5 sets are chosen from a searchable list
(several at once), and "Version unverified" shows every card whose print is
still open.

Card properties (since 1.26.0): pick the game at the top of the filter sheet
and only that game's properties are listed below. For Magic: card type
(creature, sorcery, instant, token …), color including multicolor, mana value
and supertype, plus subtype, keyword, power and toughness. For Yu-Gi-Oh: card
kind (monster, spell, trap, token), monster kind (normal, effect, ritual,
fusion, synchro, Xyz, link, pendulum), attribute, level or rank, spell and
trap kind and ability (tuner, flip …), plus type, archetype, link rating,
pendulum scale, ATK and DEF. Only what occurs in your library is offered. A
game switched off in the settings does not appear; with a single game there
is nothing to pick. Within one property the choices are alternatives, across
properties all must hold. Magic subtypes and keywords are shown in English,
and color means color identity. Since 1.26.1 the sheet reads from top to
bottom: each section lists only what fits the choices above it (pick spell
and monster kind, attribute and level go away), and the result and Reset stay
in place below the title. For colors, any of the chosen ones is enough by
default; Multicolor shows only cards with exactly the chosen colors (black
and red: only the black-red ones), Single color only cards with one color.

Several cards at once (since 1.24.0): a long press on a card, or Select in
the menu, starts a selection; tapping adds or removes cards. The top shows
count and value of the selection, the bottom three buttons: Folder moves the
selected cards into a folder, Edit sets condition, language, foil, rarity,
proxy and purchase price for all of them, and More holds add to deck (since
1.25.0: the deck gets as many of each selected card as it still lacks up to
the selected number, so nothing is doubled), plan to sell, share or export
just the selection, and remove (after asking).

Scanning together (since 1.24.0): whoever scans along shares their collection
as a file. In the opened collection the button "Add to my library" leads to
a confirmation that names how many cards will be added and lets you pick a
folder. Only its button puts the cards into your own library; Undo takes them
out again right after. If the same person sends a newer file later, Deckfux
knows what you already added and can add only what is new.

Tap the collection value to open the Value page: the history as a line, the
winners and losers among your cards and, for cards with a purchase price, gain
and loss since you bought them. The app records the history itself, on every
day it runs, so it starts when version 1.5.0 is installed. The line shows the
cards in your library today at each day's prices, so adding or removing cards
does not count as gain or loss. On every card,
"Price history" shows how its price has moved since then; cards with a price
alert are recorded too, even if you do not own them.

<p align="center">
  <img src="docs/screenshots/en/ios/wert.jpg" width="200" alt="Collection value over time, winners and losers">
  <img src="docs/screenshots/en/ios/album.jpg" width="200" alt="Library as album">
  <img src="docs/screenshots/en/ios/bibliothek-dunkel.jpg" width="200" alt="Library in dark mode">
  <img src="docs/screenshots/en/ios/album-dunkel.jpg" width="200" alt="Album in dark mode">
</p>

### Decks

Formats for Magic (Standard, Pioneer, Modern, Legacy, Vintage, Pauper, EDH,
Brawl, Limited) and Yu-Gi-Oh (Advanced, Traditional, Speed Duel, GOAT, Edison)
with rule hints. The banned and restricted lists of Magic and the Forbidden &
Limited list of Yu-Gi-Oh are checked once a day (and on demand under Settings,
Card data), each card per format: banned in Modern, restricted in Vintage,
limited in GOAT. GOAT, Edison and Speed Duel also check the card pool. The
library filters by format and by banlist status. EDH with commander, colour
identity and the Commander Brackets: Game Changers, mass land denial, extra turns and two-card combos.
For each card the app shows how many you own, marks proxies and copies the
missing cards as a wants list for Cardmarket.

A deck has its sections: main deck and sideboard for Magic, Main, Extra and
Side Deck for Yu-Gi-Oh. Deckfux puts Fusion, Synchro, Xyz and Link monsters
into the Extra Deck by itself. Pasted lists keep their sections (Arena,
Moxfield, MTGO, YDK), copied lists name them. Statistics show mana curve,
colours and card types, for Yu-Gi-Oh monsters, spells and traps. The sample
hand shuffles the deck and draws the opening hand, with mulligans for Magic.
Folders group decks, for example for a tournament or for ideas; the deck list
can show a single folder.

For playing, Deckfux counts life (icon at the top of the Decks tab, or the
same icon at the top of a deck, which starts in that deck's format). Game,
format and, for Magic, the number of players sit above the panels and can be
changed there; adding or removing players keeps the running game, and a tap
on a player's name changes the name and the color. Every player has a color
of their own: it is drawn at the start of a game (as different from the
others as possible), and one you pick yourself stays with your seat. Magic: one panel per player for two to six
players, turned towards the players; tap to change life by 1, hold for 10;
poison, commander damage, commander tax and other counters per player.
Yu-Gi-Oh: a calculator for both players' Life Points (type an amount, then
subtract, add or halve). Both come with dice, coin, a draw for who goes
first, a history and undo. The state survives closing the app.

Since 1.27.0 the version picker of a deck card names first what you own
(*From your library*, with quantity, rarity, condition, language and folder),
then the other versions. The sheet of a deck card lists under *From the
library* the copies the line draws on; tapping one opens the library's card
sheet, and what you change there (rarity, condition, language, folder …)
holds for deck and library alike, because it is the same copy. For Yu-Gi-Oh
the deck line names the rarity of these copies. Cards you do not own are set
through *Choose version* as before. Since 1.29.7 a deck row puts print code and
rarity before the set name, so a long set name no longer cuts them off; the
note *without a price* in the deck header counts cards, not lines; and the
statistics show the bar for white clearly in the light theme.

<p align="center">
  <img src="docs/screenshots/en/ios/deck.jpg" width="200" alt="Yu-Gi-Oh deck">
  <img src="docs/screenshots/en/ios/edh-dunkel.jpg" width="200" alt="EDH deck in dark mode">
  <img src="docs/screenshots/en/ios/decks-dunkel.jpg" width="200" alt="Deck overview in dark mode">
</p>

### Trade, Cardmarket and more

- **Trade:** sales (planned, sold, to ship, shipped, arrived) and purchases
  with status and a wants list. Long press selects several entries; the bar
  at the bottom then says what happens to them: set status, copy, delete.
  Deckfux does not buy or sell by itself. Since 1.22.1 trade and library
  work as one: a sale takes exactly the planned copy out of the library,
  going back to "planned" puts it back, and an arrived purchase brings its
  price along as the purchase price. Since 1.29.7 a row shows the price of
  a single copy once and keeps condition and language in full, even next to
  a long Yu-Gi-Oh rarity. Since 1.32.0 the search field in Trade searches as
  you type: under "Sales" the matching cards of your library appear below
  it, each under the name your input matches (a tap plans one copy), under
  "Purchases" the matching cards from the card data (a tap leads to the
  versions).
- **Selling suggestions:** shows which cards of your collection are worth a
  chosen amount or more and so worth selling. Tap cards and plan them for
  sale at the bottom, or all at once. Cards one of your decks needs are
  listed separately.
- **Price of a card:** Cardmarket's trend or its lowest price, your choice
  under Settings, Cardmarket prices (since 1.34.0, default trend). The
  choice applies at once wherever the app shows or adds up a price: library
  and deck values, sorting and filtering by value, selling suggestions,
  trade, price alerts, the scan result and a shared collection. A card
  without a lowest price keeps the trend. The value history records both
  prices per day from 1.34.0 on, so with "Lowest price" the line starts on
  the first day it was recorded.
- **Price alert:** set a target price for a card. Deckfux tells you once the
  Cardmarket price reaches it, with a notification while the app is closed
  whenever the phone allows the background check (no server involved, so
  there is no guarantee; at the latest you see it when you open the app).
- **Cardmarket:** the website embedded in the app, with your own account.
- **Card images:** downloaded only when a card is scanned or shown, then
  kept. If you like, download them in advance: all of a game or single sets
  found by search, on Wi-Fi only if you wish. The app keeps to the rate
  limits of its sources wherever it asks from (card data, images on
  screen, the scan, downloads in advance) and pauses when a server answers
  429, even across a restart.
- **Network use:** the About page lists every connection the app makes:
  what it sends, when and where.
- **Light and dark mode**, or as the device.
- **Backup** as a file, for example for a new phone: library with folders, decks, trades, price alerts, value history
  and, since 1.35.0, the settings, the version remembered per card, the price history of every card, collections
  shared by others and what the app has learned about rarities on Cardmarket. Card data, prices and images are not
  in it; the app downloads them again. On import the app checks the file first; if anything fails, everything stays
  as it was. “Backup and erase” can also erase all app data; the app then starts as if new.
- **Updates** from this repository, checked once a day (Android).

<p align="center">
  <img src="docs/screenshots/en/ios/handel.jpg" width="200" alt="Sales with status">
  <img src="docs/screenshots/en/ios/verkaufsvorschlag.jpg" width="200" alt="Selling suggestions: cards from an amount up, deck cards listed separately">
  <img src="docs/screenshots/en/ios/preisalarm.jpg" width="200" alt="Price alerts: reached and waiting">
  <img src="docs/screenshots/en/ios/ueber.jpg" width="200" alt="About page">
</p>

### On Android

<p align="center">
  <img src="docs/screenshots/en/android/bibliothek.jpg" width="200" alt="Library on Android">
  <img src="docs/screenshots/en/android/karte.jpg" width="200" alt="Card view on Android">
  <img src="docs/screenshots/en/android/deck.jpg" width="200" alt="Yu-Gi-Oh deck on Android">
  <img src="docs/screenshots/en/android/album-dunkel.jpg" width="200" alt="Album in dark mode on Android">
</p>

<sub>Screenshots with sample cards, prices from Cardmarket as of 3 December 2026.</sub>

**Android and iPhone side by side** (as of 1.35.1, 20 December 2026): both
apps are built from the same code and have the same features. Four things
exist on the iPhone only, because they depend on its camera: the focus slider
while autofocus is off (on Android a tap focuses once), autofocus limited to
the near range, 48-megapixel photos on the *Several cards per photo* page and focusing
card by card while panning. Only Android checks for updates inside the app.
Price alerts are checked in the background about every four hours on Android
and whenever iOS allows it on the iPhone. The scan reads one camera frame in
57 to 80 ms in the Android emulator and in 38 to 50 ms in the iPhone
simulator (`integration_test/tempo_test.dart`, 16 test photos): Google's
text recognition works through all reads of an app one after another on
Android, while both passes run at once on the iPhone. This comparison has
not been measured on real devices.

Brought in line in 1.35.1. On Android: the Back button now only ends a
selection in the library and in trade (it used to switch to the scan as
well); *Photograph the set code up close* keeps focusing continuously like
the scan; when the camera is denied, a button leads to the system settings;
the microphone is no longer listed among the permissions; a file field on a
Cardmarket page opens the file chooser; with *Camera in 4K* the scan reads
only the area of the card. On the iPhone: swiping from the left edge goes
back inside the Cardmarket tab; the photo of the set code goes straight to
text recognition instead of through a re-saved file (0.3 instead of 2.6 s
at 12 megapixels in the simulator, read identically;
`integration_test/fotodatei_test.dart`).

## Installing and updates

**Android:** download `Deckfux-x.y.z-android.apk` from the
[latest release](https://github.com/StoveCode/Deckfux_OpenTCG/releases/latest)
and open it on the phone (allow installing from your browser once). Once a
day Deckfux checks the releases of this repository. When a newer version
exists, it says so and offers the new APK (Settings, *About Deckfux*, can be
turned off). Updates install over the old version and keep your data, because
every release is signed with the same key.

**iOS:** there is no App Store version. Build it yourself with Xcode, see
[Build](#build).

On first start the app offers to download the card data (Magic about 81 MB,
German Magic names about 408 MB, Yu-Gi-Oh about 4 MB, German Yu-Gi-Oh about
25 MB), only for the games you chose. Without them it searches online.

## Support

Deckfux is free, without ads and without a subscription. If it helps you, I'm
happy about a coffee:

<p>
  <a href="https://ko-fi.com/stovecode"><img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Support Deckfux on Ko-fi"></a>
</p>

Bugs and ideas are welcome as [issues](https://github.com/StoveCode/Deckfux_OpenTCG/issues).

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
signing. How a release is made: [RELEASING.md](RELEASING.md) (German).

Every text the app shows goes through `tr('Deutsch', 'English')` from
`lib/core/language.dart`, German first. `python3 tool/l10n_check.py` lists
strings in `lib/` that look German and are not wrapped yet.

## Technical documentation

Architecture, data, scan logic, features and development are documented in
[doku/](doku/README.md) (German). It runs with Docker:

    docker compose -f doku/docker-compose.yml up -d --build

Then open http://localhost:8080.

## Data sources and terms

Deckfux bundles no card data. It downloads them at runtime from:

| Source | Used for | Terms |
| --- | --- | --- |
| [Scryfall](https://scryfall.com/docs/api) | Magic cards, images, formats, banned lists, Game Changers | Free API; no paywall, add value, do not imply endorsement, keep artist and copyright visible on images, respect rate limits |
| [YGOPRODeck](https://ygoprodeck.com/api-guide/) | Yu-Gi-Oh cards, images, card pools (TCG, GOAT, Edison, Speed Duel), GOAT list, card text | Rate limit 20 requests/s; download data and images once and store them locally (the app caches every image on the device) |
| [yaml-yugi](https://github.com/DawnbrandBots/yaml-yugi) (DawnbrandBots) | German Yu-Gi-Oh names, prints and rarities; Forbidden & Limited list ([yaml-yugi-limit-regulation](https://github.com/DawnbrandBots/yaml-yugi-limit-regulation)) | AGPL-3.0 |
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
its own. Camera images are processed on the device. In the app, Settings,
*About Deckfux*, *Network use* lists every connection with destination, time
and content.

## License

The code is licensed under the
[PolyForm Noncommercial License 1.0.0](LICENSE), see also [NOTICE](NOTICE)
and [TRADEMARKS.md](TRADEMARKS.md). The source is public, but Deckfux is
"source available", not open source as the Open Source Initiative defines it:

- You may use, copy, change and share the app and its code for any
  noncommercial purpose, for example privately, as a hobby, or in a charitable
  or educational organization.
- Commercial use is not allowed, and that includes selling the app or a
  changed copy of it.
- Whoever passes on the code or a copy must include the license terms and the
  `Required Notice` line from [NOTICE](NOTICE) that names the author.
- Copies and forks must not be called "Deckfux" or use the fox logo, see
  [TRADEMARKS.md](TRADEMARKS.md).
- For any other license, get in touch through
  [github.com/StoveCode](https://github.com/StoveCode).
- Earlier versions keep their license: up to and including 1.1.0 the Apache
  License 2.0 (tags up to `v1.1.0`), from 1.1.1 until the switch the Apache
  License 2.0 with the Commons Clause. The LICENSE file in each release tag
  applies to that release.
- Contributions: see [CONTRIBUTING.md](CONTRIBUTING.md).

### Why this license?

Deckfux is meant to stay free and to be available in the app stores. That
narrowed the choice:

- Copyleft licenses such as the GPL are considered incompatible with the terms
  of Apple's App Store. The Free Software Foundation
  [said so in 2010](https://www.fsf.org/news/2010-05-app-store-compliance)
  when GNU Go was in the store, and in January 2011
  [VLC was removed from the App Store](https://www.engadget.com/2011-01-08-vlc-app-removed-from-app-store.html)
  over the same conflict.
- Permissive licenses such as MIT or Apache 2.0 work in app stores, but they
  allow anyone to publish the app under their own name and make money with it.
- The Commons Clause used from 1.1.1 on is an add-on to the Apache License and
  only rules out selling. PolyForm Noncommercial is a single license text that
  allows noncommercial use only.

So it had to be a license that keeps the code public and free to use, still
lets the app go into the stores, and stops others from passing off a copy as
their own and earning money with it. PolyForm Noncommercial does that.

Card data are not part of this repository and keep the terms of their
sources, see [THIRD_PARTY.md](THIRD_PARTY.md).
