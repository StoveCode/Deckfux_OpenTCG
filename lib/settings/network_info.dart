import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/edition.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../scan/frame_reading.dart';

/// Über Deckfux → Datenverkehr: jede Verbindung, die die App aufbaut, mit
/// Ziel, Zeitpunkt und Inhalt. Die Liste folgt dem Code; kommt ein Abruf
/// dazu, gehört er hierher (der Test `network_info_test` vergleicht die
/// Server hier mit denen im Code).
///
/// [updates]: Die App fragt bei GitHub nach neuen Versionen (nur die Fassung
/// von GitHub auf Android). Was nur ein anderes System oder eine andere
/// Fassung betrifft, nennt die Seite nicht: Apple untersagt in der App jeden
/// Hinweis auf andere Plattformen, und Ko-fi gibt es in den Stores nicht.
List<Widget> networkInfo(BuildContext context, {required bool updates}) {
  final theme = Theme.of(context);
  final iphone = theme.platform == TargetPlatform.iOS;
  // Ohne eigene Update-Frage kommt die App aus einem Store. Die Fassung von
  // GitHub fragt nur auf dem iPhone nicht, wo die App aus dem App Store kommt.
  final store = appEdition.store ?? 'App Store';
  final magic = gameShown(Game.magic), yugioh = gameShown(Game.yugioh);
  Widget text(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.xl),
        child: Text(s, style: theme.textTheme.bodyMedium),
      );
  GroupRow host(String name, String what) => GroupRow(title: name, subtitle: what);
  return [
    text(tr(
        '$appName hat keinen eigenen Server, kein Konto und keine Werbung und wertet nicht aus, was du tust. '
            'Bibliothek, Decks, Handel, Scan-Protokoll und Kamerabilder bleiben auf dem Gerät.\n\n'
            'Ins Netz geht die App nur, um öffentliche Kartendaten, Bilder und Preise zu holen. Jede Verbindung '
            'ist verschlüsselt (HTTPS). Der Server sieht dabei wie bei jedem Abruf die IP-Adresse des Geräts '
            'und die Kennung „${CardImageStore.userAgent}“. Ein Konto, eine Gerätenummer oder deine Sammlung '
            'schickt die App nie mit.',
        '$appName has no server of its own, no account and no ads, and does not track what you do. '
            'Library, decks, trade, scan log and camera images stay on the device.\n\n'
            'The app goes online only to fetch public card data, images and prices. Every connection is '
            'encrypted (HTTPS). As with any request, the server sees the IP address of the device and the '
            'identifier “${CardImageStore.userAgent}”. The app never sends an account, a device number or '
            'your collection.')),
    Group(
      title: 'Scan',
      footer: tr(
          'Die Texterkennung stammt von Google (ML Kit) und läuft auf dem Gerät: Kein Bild und kein gelesener '
              'Text verlässt es. Laut Google schickt ML Kit aber selbst Messwerte an Google: Gerätemodell und '
              'Betriebssystem, Name und Version der App, eine zufällige Kennung der Installation, Laufzeiten '
              'und Fehlercodes. Abschalten kann $appName das nicht.',
          'Text recognition comes from Google (ML Kit) and runs on the device: no image and no recognized text '
              'leaves it. According to Google, ML Kit itself sends metrics to Google: device model and operating '
              'system, name and version of the app, a random per-installation identifier, timings and error '
              'codes. $appName cannot switch this off.'),
      children: [
        host(tr('Auf dem Gerät', 'On the device'), tr('Kamerabild lesen, Karte erkennen', 'Read the camera image, recognize the card')),
        host('Google', tr('Messwerte der Texterkennung, von ML Kit gesendet', 'Text recognition metrics, sent by ML Kit')),
      ],
    ),
    Group(
      title: tr('Karte nachschlagen', 'Card lookup'),
      footer: tr(
          'Wann: nur, wenn die Kartendaten auf dem Gerät eine Karte nicht kennen oder nicht geladen sind, beim '
              'Scan, bei der Suche von Hand und beim Import einer Liste.'
              '${magic ? ' Bei einem deutschen Magic-Exemplar fragt die Auswahl der Version außerdem nach Drucken, die es nur auf Deutsch gibt.' : ''}\n'
              'Was: der gelesene oder eingetippte Kartenname, Set-Kürzel und Nummer oder der Druckcode.',
          'When: only if the card data on the device does not know a card or is not downloaded, while '
              'scanning, searching manually and importing a list.'
              '${magic ? ' For a German Magic copy, choosing the version also asks for prints that exist only in German.' : ''}\n'
              'What: the recognized or typed card name, set code and number, or the print code.'),
      children: [
        if (magic) host('api.scryfall.com', 'Scryfall · Magic'),
        if (yugioh) host('db.ygoprodeck.com', 'YGOPRODeck · Yu-Gi-Oh'),
      ],
    ),
    Group(
      title: tr('Kartenbilder', 'Card images'),
      footer: tr(
          'Wann: wenn eine Karte zum ersten Mal gescannt oder angezeigt wird; danach liegt das Bild auf dem '
              'Gerät. Wer unter „Kartenbilder“ das Laden vorab einschaltet, holt die Bilder stattdessen in '
              'einem Zug.\n'
              'Was: nur die Adresse des Bildes. Der Server erfährt also, um welche Karte es geht.',
          'When: the first time a card is scanned or shown; after that the image is on the device. If you '
              'switch on downloading in advance under “Card images”, the images are fetched in one go instead.\n'
              'What: only the address of the image. So the server learns which card it is about.'),
      children: [
        if (magic) host('cards.scryfall.io', 'Scryfall · Magic'),
        if (yugioh) host('images.ygoprodeck.com', 'YGOPRODeck · Yu-Gi-Oh'),
      ],
    ),
    Group(
      title: tr('Kartendaten', 'Card data'),
      footer: tr(
          'Wann: beim Laden unter „Kartendaten“. Danach fragt die App höchstens einmal am Tag je Spiel nach '
              'Neuem, bei den deutschen Yu-Gi-Oh-Namen einmal pro Woche, und holt alle paar Tage die Liste '
              'der Sets.\n'
              'Was: reine Downloads, die App schickt nichts mit.',
          'When: on downloading under “Card data”. After that the app asks for news at most once a day per '
              'game, once a week for the German Yu-Gi-Oh names, and fetches the list of sets every few days.\n'
              'What: plain downloads, the app sends nothing along.'),
      children: [
        if (magic)
          host('api.scryfall.com, data.scryfall.io', tr('Scryfall · Magic, Englisch und Deutsch', 'Scryfall · Magic, English and German')),
        if (yugioh) host('db.ygoprodeck.com', 'YGOPRODeck · Yu-Gi-Oh'),
        if (yugioh) host('dawnbrandbots.github.io', tr('yaml-yugi · Yu-Gi-Oh auf Deutsch', 'yaml-yugi · Yu-Gi-Oh in German')),
      ],
    ),
    Group(
      title: tr('Preise', 'Prices'),
      footer: tr(
          'Wann: beim Öffnen der App und während sie läuft, höchstens alle drei Stunden. Die App fragt, ob '
              'sich die Datei geändert hat, und lädt sie nur dann. Wartet ein Preisalarm, prüft sie das auch '
              'im Hintergrund, ${iphone ? 'wann iOS es erlaubt' : 'etwa alle vier Stunden'}.\n'
              'Was: reine Downloads ohne Anmeldung. Die Datei enthält alle Preise; welche Karten du hast '
              'oder beobachtest, erfährt Cardmarket dabei nicht.',
          'When: on opening the app and while it runs, at most every three hours. The app asks whether the '
              'file has changed and downloads it only then. If a price alert is waiting, it also checks in '
              'the background, ${iphone ? 'whenever iOS allows' : 'about every four hours'}.\n'
              'What: plain downloads without login. The file holds all prices; Cardmarket does not learn '
              'which cards you own or watch.'),
      children: [
        host('downloads.s3.cardmarket.com', tr('Cardmarket · Preise und Katalog', 'Cardmarket · prices and catalog')),
      ],
    ),
    Group(
      title: tr('Decks und Kartentexte', 'Decks and card texts'),
      footer: tr(
          'Wann: wenn du Decks öffnest, in der Bibliothek das Filterblatt öffnest oder einen Kartentext aufrufst '
              'und die Angaben auf dem Gerät fehlen; danach sind sie gemerkt. Die Formate einer Magic-Karte '
              'fragt die App neu, wenn ein neues Set erschienen ist, spätestens nach drei Monaten. Die '
              'Bannlisten und die Game Changer kommen höchstens einmal am Tag, die Bannlisten auch über '
              '„Kartendaten“.\n'
              'Was: die Namen der betroffenen Karten. Die Bannlisten sind reine Downloads.'
              '${magic ? ' An Commander Spellbook geht die Kartenliste eines Commander-Decks, wenn sie sich seit der letzten Prüfung geändert hat.' : ''}',
          'When: when you open decks, open the filter sheet in the library or open a card text and the details are '
              'missing on the device; after that they are remembered. The app asks again for the formats of '
              'a Magic card when a new set has been released, after three months at the latest. The banned '
              'lists and the game changers arrive at most once a day, the banned lists also via “Card data”.\n'
              'What: the names of the cards concerned. The banned lists are plain downloads.'
              '${magic ? ' The card list of a Commander deck goes to Commander Spellbook when it has changed since the last check.' : ''}'),
      children: [
        if (magic)
          host('api.scryfall.com',
              tr('Scryfall · Farben, Manawert, Typ, Eigenschaften, Formate, Bannlisten, Kartentext',
                  'Scryfall · colors, mana value, type, properties, formats, banned lists, card text')),
        if (yugioh)
          host('db.ygoprodeck.com',
              tr('YGOPRODeck · Kartenart, Eigenschaften, Kartentext', 'YGOPRODeck · card kind, properties, card text')),
        if (yugioh)
          host('dawnbrandbots.github.io',
              tr('yaml-yugi · Liste der verbotenen und limitierten Karten', 'yaml-yugi · Forbidden & Limited list')),
        if (magic)
          host('backend.commanderspellbook.com',
              tr('Commander Spellbook · Bracket und Combos', 'Commander Spellbook · bracket and combos')),
      ],
    ),
    Group(
      title: 'Cardmarket',
      // Die Abfrage im Hintergrund gibt es nur in der Fassung von GitHub; in
      // den Stores bleibt der Reiter dafür bei Cardmarket.
      footer: tr(
          'Wann: wenn du den Reiter Cardmarket öffnest oder von einer Karte dorthin springst. '
              '${appEdition.backgroundLookup ? 'Außerdem '
                  'einmal im Hintergrund, wenn eine Yu-Gi-Oh-Karte eine Seltenheit bekommt und Cardmarket sie in '
                  'mehreren Versionen führt: Dann öffnet $appName unsichtbar die Seiten dieser Versionen, um zu '
                  'erfahren, welche Version welche Seltenheit ist.' : 'Von sich aus öffnet $appName dort nichts. '
                  'Der Reiter zeigt nur Cardmarket und beim Bezahlen PayPal; andere Links öffnet der Browser '
                  'deines Geräts.'}\n'
              'Was: alles, was ein Browser auf dieser Seite auch sendet, samt deiner Anmeldung und den Cookies '
              'der Seite. Das geht direkt an Cardmarket; $appName liest davon nur Adresse und Titel der Seite.',
          'When: when you open the Cardmarket tab or jump there from a card. '
              '${appEdition.backgroundLookup ? 'Also once in the background when '
                  'a Yu-Gi-Oh card gets a rarity and Cardmarket lists it in several versions: $appName then opens '
                  'the pages of these versions invisibly to learn which version is which rarity.' : '$appName '
                  'opens nothing there on its own. The tab shows only Cardmarket and, when paying, PayPal; your '
                  'device\'s browser opens other links.'}\n'
              'What: everything a browser would send on this site too, including your login and the cookies '
              'of the site. This goes straight to Cardmarket; $appName only reads the address and title of the '
              'page.'),
      children: [
        host('www.cardmarket.com', tr('Die Webseite, in der App angezeigt', 'The website, shown inside the app')),
      ],
    ),
    Group(
      title: tr('Karte am Bild erkennen', 'Recognizing a card by its image'),
      footer: tr(
          'Wann: beim ersten Start und danach alle zwei Wochen, je Spiel eine Datei (Yu-Gi-Oh etwa 0,5 MB, '
              'Magic etwa 2,6 MB). Sie enthält zu jedem Kartenmotiv eine kurze Prüfsumme; damit findet der Scan '
              'auch Karten, deren Titel er nicht lesen kann. Die Datei liegt bei GitHub, das sie über seinen '
              'Speicher ausliefert.\n'
              'Was: nur die Frage nach der Datei.',
          'When: on first start and every two weeks after that, one file per game (Yu-Gi-Oh about 0.5 MB, Magic '
              'about 2.6 MB). It holds a short checksum of every card artwork; with it, the scan also finds cards '
              'whose title it cannot read. The file is hosted on GitHub, which delivers it from its storage.\n'
              'What: only the request for the file.'),
      children: [
        host('github.com', tr('GitHub · Datei mit den Kartenmotiven', 'GitHub · file with the card artworks')),
        host('release-assets.githubusercontent.com', tr('GitHub · Speicher der Datei', 'GitHub · storage of the file')),
      ],
    ),
    Group(
      title: 'Updates',
      footer: updates
          ? tr(
              'Wann: einmal am Tag beim Öffnen der App. Abschalten: Über $appName, „Automatisch nachsehen“.\n'
                  'Was: nur die Frage nach der neuesten Version.',
              'When: once a day on opening the app. Switch off: About $appName, “Check automatically”.\n'
                  'What: only the question for the latest version.')
          : tr('Updates kommen aus dem $store. Die App fragt selbst nicht danach.',
              'Updates come from the $store. The app does not ask for them itself.'),
      children: [
        if (updates)
          host('api.github.com', tr('GitHub · neueste Version von $appName', 'GitHub · latest version of $appName'))
        else
          host(tr('Keine Verbindung', 'No connection'), store),
      ],
    ),
    Group(
      title: tr('Nur, wenn du es antippst', 'Only when you tap it'),
      footer: tr(
          'Diese Links öffnen sich im Browser des Geräts, nicht in der App. Sicherung, geteilte Sammlung und '
              'CSV-Export erzeugt die App als Datei und übergibt sie dem Teilen-Dialog des Geräts: Wohin sie '
              'gehen, bestimmst du.',
          'These links open in the browser of the device, not in the app. Backup, shared collection and CSV '
              'export are created as a file and handed to the share dialog of the device: you decide where '
              'they go.'),
      children: [
        // Die Datenschutzerklärung liegt bei GitHub. Neuigkeiten und APK
        // kommen nur über die Update-Frage dazu.
        host(
          'github.com',
          updates
              ? tr('Datenschutzerklärung, Neuigkeiten, Download der APK', 'Privacy policy, news, APK download')
              : tr('Datenschutzerklärung', 'Privacy policy'),
        ),
        if (appEdition.donations) host('ko-fi.com', tr('$appName unterstützen', 'Support $appName')),
      ],
    ),
    text(tr(
        'Rücksicht auf die Quellen: Die App hält deren Abruflimits ein, gleich von wo aus sie fragt (Scryfall '
            'höchstens zwei Abrufe pro Sekunde, YGOPRODeck acht, Yu-Gi-Oh-Bilder zehn, beim Laden vorab fünf, '
            'Magic-Bilder acht zugleich). Antwortet ein Server mit „zu viele Abrufe“ (429), fragt die App ihn '
            'für die verlangte Zeit nicht mehr, auch nicht nach einem Neustart.',
        'Respect for the sources: the app keeps to their rate limits wherever it asks from (Scryfall at most '
            'two requests per second, YGOPRODeck eight, Yu-Gi-Oh images ten, five when downloading in advance, '
            'Magic images eight at a time). If a server answers “too many requests” (429), the app stops asking '
            'it for the time required, even after a restart.')),
  ];
}

/// Die Server, die [networkInfo] nennt: für den Abgleich mit dem Code. In
/// den Fassungen für die Stores fehlen davon `api.github.com` und `ko-fi.com`.
const List<String> networkHosts = [
  'api.scryfall.com',
  'data.scryfall.io',
  'cards.scryfall.io',
  'db.ygoprodeck.com',
  'images.ygoprodeck.com',
  'dawnbrandbots.github.io',
  'downloads.s3.cardmarket.com',
  'backend.commanderspellbook.com',
  'www.cardmarket.com',
  'api.github.com',
  'github.com',
  'release-assets.githubusercontent.com',
  'ko-fi.com',
];
