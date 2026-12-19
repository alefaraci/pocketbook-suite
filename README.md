# PocketBook Suite for KOReader

A personal suite that makes [KOReader](https://github.com/koreader/koreader) on a PocketBook look and behave like the PocketBook's own reader: the **PocKoBook** plugin, a few KOReader user patches, and two optional home servers.

At its core:
- **[PocketBook integration](#pocketbook-integration)** — the home screen, dark mode, G-sensor, panel, keyboard and Wi-Fi kept in step with KOReader.
- **Three home screen apps** — **[Stats](#stats)** (reading statistics), **[Quotes](#quotes)** (every book's highlights and notes) and **[News](#news)** (a daily newspaper edition).
- **[Reader screens](#reader-screens)** — PocketBook-style *Contents*, *Bookmarks* and *Book info* screens over KOReader's reading view, with a slim bottom bar and a bigger dog-ear.
- **[Selection popup](#selection-popup)** — one row of icons on a selection: *Highlight*, *Note*, *Wikipedia*, *Translate*, *Dictionary*, *Magic Lens*.
- **[Dictionary](#dictionary)** — the firmware's dictionary look, with Wikipedia one tap away and a *Dictionaries* screen for your vocabulary.
- **[Magic Lens](#magic-lens)** — an AI recap of the book *so far*, with its characters, places, themes and timeline. No spoilers past your page.

Every part has its own switch in [`pockobook.koplugin/pockobook/features.lua`](pockobook.koplugin/pockobook/features.lua): `true` turns it on, `false` leaves KOReader's own in its place.

Tested only on a **PocketBook Era Lite (PB710)**, firmware 6.11, with **KOReader v2026.07.1**. Other PocketBook models may work. That hasn't been tried.

## Install

With the reader connected over USB (it mounts as a FAT volume, the device's `/mnt/ext1`):

1. **The plugin:** copy `pockobook.koplugin/` to `applications/koreader/plugins/`.
2. **The patches** (optional): copy the files you want from `patches/` to `applications/koreader/patches/`. `2-pockobook-cambio-libro.lua` also needs `launchers/koreader.app` in place of `applications/koreader.app`: one without the other does nothing.
3. **The apps** (optional): copy `launchers/Stats.app`, `Quotes.app` and `News.app` to `applications/`. The firmware lists them among the applications, and from there they can go in the home screen's dock.
4. **Settings** (optional): `examples/pockobook-replay.lua` (Magic Lens) and `examples/pockobook-news.lua` (News) go in `applications/koreader/settings/`, with your own address, key or token. Use the `.lua` extension, never `.txt`: the PocketBook library lists every `.txt` file as a book.

Close KOReader before you copy, then power the reader off and on (a real shutdown).

## Features

| Feature | Description |
| --- | --- |
| [**PocketBook integration**](#pocketbook-integration) | Home screen, dark mode, G-sensor, panel, keyboard, status bar, light, Wi-Fi |
| [**Stats**](#stats) | Home screen app: reading time, goals, streaks, a 6-month calendar and per-book statistics with a cover flow |
| [**Quotes**](#quotes) | Home screen app: every book's highlights, notes and vocabulary words, opened in the book at the note |
| [**News**](#news) | Home screen app: a daily newspaper edition built by your own server from RSS feeds |
| [**Reader screens**](#reader-screens) | **Contents**, **Bookmarks** and **Book info** in the firmware's style; slim bottom bar; bigger dog-ear |
| [**Selection popup**](#selection-popup) | One row of icons on a selection, instead of KOReader's menu of buttons |
| [**Dictionary**](#dictionary) | Firmware-style dictionary window, with a **Wikipedia** button and the vocabulary builder |
| [**Dictionaries screen**](#dictionaries-screen) | The vocabulary of the open book, of every book, and the lookup history |
| [**Magic Lens**](#magic-lens) | AI **recap**, **characters**, **places**, **themes** and **timeline** up to your page; a card from a selected name |
| [**Bottom menu**](#bottom-menu) | A **font** tab and rows for alignment, headings, hyphenation, indent and paragraph spacing |

---

### PocketBook integration

| | |
|:---:|:---:|
| ![home](./assets/home.png) | ![home](./assets/home-2.png) |

- **Home screen** — the book open in KOReader shows as the last one opened, with its progress. The place in an EPUB goes both ways between KOReader and the PocketBook's own reader, to the paragraph. Favourites and the *read* mark are kept the same in both. The apps sit in the dock.
- **Turned-off screen** — the cover of the last book read (choose *book cover* for both logos in the PocketBook's settings).
- **Dark mode** — KOReader's night mode follows the system's, both ways, and is drawn as the firmware's own apps are (needs `patches/2-pockobook-modalita-scura.lua`).
- **G-sensor** — KOReader's rotation follows the PocketBook's, both ways. A book opens the way the device is held now.
- **Panel** — a swipe down from the top of the page opens the PocketBook's panel.
- **Keyboard** — the firmware's keyboard, wherever a book is open.
- **Status bar** — flight mode, Bluetooth, headphones and audio, and Wi-Fi switched on but not connected.
- **Light** — drag up or down an edge of the page to set the brightness or the warmth, with the level shown as on the firmware.
- **Wi-Fi** — kept alive while connected, and reconnected in the background after a standby (or turned off if it can't connect).

>[!Warning]
> Some of these write to the PocketBook's own files: `home_sync`, `reader_position_sync`, `favorite_sync` and `finished_sync` update the open book's row in the library database (`system/explorer-3/explorer-3.db`); `power_logos` writes `system/logo/bookcover`. Set them to `false` if you'd rather KOReader didn't touch those files.

---

### Stats

KOReader's reading statistics as an app of its own on the home screen. The first page has the totals: reading time, pages, finished books, today, this week and this month, the current and best streak and the average session. Under them, **reading goals** (per day, week, month and year) and a **6-month calendar** of the days read.

Swipe to the second page for a **cover flow** of your books, each with its sessions, pages, speed, time left, the estimated end and a chart of the pages read per day.

| Totals and goals | A book |
|:---:|:---:|
| ![stats](./assets/stats.png) | ![stats book](./assets/stats-book.png) |

| <img src="./assets/stats-coverflow.png" width="400"> |
|:--:|

---

### Quotes

Every book's highlights and notes in one app, like the PocketBook's own *Notes* app. The list shows the books with how many notes each has, and opens a book's notes in the order they come in the book: highlights, comments and the words added to the vocabulary. Notes can be searched, sorted, expanded, collapsed, selected several at once and deleted. **Open book** opens KOReader at that note.

| Books | Notes |
|:---:|:---:|
| ![quotes](./assets/quotes.png) | ![quotes notes](./assets/quotes-notes.png) |

| <img src="./assets/quotes-menu.png" width="400"> |
|:--:|

---

### News

A daily newspaper on the reader. Your own [News server](#servers) reads your RSS feeds, groups the same story from several sources, and has Claude Code write each article in your language, with a photo. The app downloads the edition and shows it as a newspaper: a front page with the lead story, the sections and the news in brief, an index by section, and articles laid out in columns.

| Front page | Index |
|:---:|:---:|
| ![news](./assets/news.png) | ![news index](./assets/news-index.png) |

| <img src="./assets/news-article.png" width="400"> |
|:--:|

---

### Reader screens

A tap in the middle of the page opens the reader menu: a top bar (back, contents, title, search, KOReader's settings), its buttons (KOReader's bottom menu, *Bookmarks*, *Notes*, *Dictionaries*, *Book info*) and a page slider. A double tap anywhere on the page opens it too. From the menu, full-screen *Contents*, *Bookmarks* and *Book info* screens are made as the firmware's own: the system status bar, a header with *back*, and a list.

At the bottom of the page, a single line: a black bar as long as the chapter read, the chapter's title, the page in the chapter and the book's percentage. A bookmarked page has a bigger dog-ear.

| Contents | Bookmarks |
|:---:|:---:|
| ![contents](./assets/contents.png) | ![bookmarks](./assets/bookmarks.png) |
| **Bookmarked page** | **Book info** |
| ![dog-ear](./assets/dogear.png) | ![book info](./assets/book-info.png) |

*Book info* shows the cover, the favourite heart, the progress in the book and in the chapter, the statistics of how the book has been read and its description.

>[!Note]
> In this version a tap at the top of the page no longer opens KOReader's top menu (switch `no_top_menu_tap`): KOReader's settings are behind the reader menu's **KOReader** button. A swipe down from the top of the page opens the PocketBook's panel.

---

### Selection popup

Select a word or a passage and a single row of icons appears under it: **Highlight**, **Add note**, **Wikipedia**, **Translate**, **Dictionary** and **Magic Lens**. Each does what KOReader's menu item does. The selection is underlined instead of filled.

| <img src="./assets/selection-popup.png" width="400"> |
|:--:|

A highlight's menu gets the same row (bin, note, Wikipedia, Translate, Dictionary), and the note windows are simplified. Translations come from **DeepL** when a DeepL API key is in `settings/pockobook-deepl-key.lua` on the reader, otherwise from Google as in KOReader.

---

### Dictionary

KOReader's dictionary window, drawn as the firmware's: the dictionary's name in the title, the word and the result count, the definition, and a bottom row with *Add to vocabulary builder* (or *Remove* when the word is already there) and a **W** button that looks the word up on Wikipedia. The pencil and the "(query : word)" line are gone.

| Dictionary | Add to vocabulary |
|:---:|:---:|
| ![dictionary](./assets/dictionary.png) | ![add to vocabulary](./assets/dictionary-add.png) |

| <img src="./assets/dictionary-remove.png" width="400"> |
|:--:|

### Dictionaries screen

From the reader menu's *Dictionary* button: KOReader's vocabulary builder and lookup history on one screen. The filter at the top right chooses between the words from the **open book**, from **all books**, and the **history** of the words looked up. Tap a word to see its definition again.

| Vocabulary | Looked up again |
|:---:|:---:|
| ![dictionaries screen](./assets/dictionaries-screen.png) | ![lookup](./assets/dictionaries-lookup.png) |

---

### Magic Lens

An AI companion for the book you're reading, from the reader menu's key button. It reads the book **up to your page and no further**, so it never spoils what comes next. Five tabs:

1. **Replay** — a recap of the story so far, in one paragraph.
2. **Characters** — who's who, with how often each is mentioned.
3. **Places** — where the story happens.
4. **Themes** — what the book is about so far.
5. **Timeline** — the events in order.

Tap a name for its card, with its other names, a description and its links to the other characters. Refresh it as you read on (it only sends the new pages) or delete it from the header.

| Create a replay | Characters |
|:---:|:---:|
| ![create](./assets/magic-lens-create.png) | ![characters](./assets/magic-lens-characters.png) |
| **A character's card** | **Places** |
| ![card](./assets/magic-lens-card.png) | ![places](./assets/magic-lens-places.png) |
| **Themes** | **Timeline** |
| ![themes](./assets/magic-lens-themes.png) | ![timeline](./assets/magic-lens-timeline.png) |

**From a selection:** select a name on the page and tap the Magic Lens icon in the popup: its card opens over the page.

| ![magic lens](./assets/magic-lens-xray.png) | ![magic lens](./assets/magic-lens-xray-2.png) |
|:---:|:---:|

Magic Lens answers in one of three ways, set in `settings/pockobook-replay.lua` (see `examples/`):

- **`server`** — your own [Magic Lens server](#servers), which runs Claude Code, the Anthropic API or an OpenAI-compatible API;
- **`anthropic`** — Anthropic's API directly, with a key from the Console;
- **`openai`** — any OpenAI-compatible API (for example Gemini).

The model and the effort can also be chosen on the reader, in *Settings ▸ Magic Lens*.

>[!Important]
> The text of the book up to your page is sent to the AI you configure, and nowhere else. With a server, its certificate is checked before the token and the text are sent.

---

### Bottom menu

KOReader's bottom menu gets one more tab, **Font**, with the fonts you have installed as buttons, serifs and sans serifs apart: KOReader's own (Noto, Free, Nimbus), the firmware's (with KOReader's *Enable system fonts*) and those added to `koreader/fonts`. The text size's tab gets rows for **Text alignment**, **Heading alignment** and **Hyphenation**, and the cog's tab rows for **First-line indent** and **Paragraph spacing**.

---

## Patches

Four KOReader user patches, in `patches/`. Each one goes in `applications/koreader/patches/`:

| Patch | What it does |
| --- | --- |
| `2-pockobook-apertura-senza-avviso.lua` | No "Opening file…" message in the middle of the screen while a book opens |
| `2-pockobook-cambio-libro.lua` | No old book on the screen when another one is opened from the home screen with KOReader running (needs `launchers/koreader.app`) |
| `2-pockobook-modalita-scura.lua` | KOReader starts in the PocketBook's dark mode as it is now |
| `2-pockobook-testo-interfaccia.lua` | KOReader's interface text at the size of the plugin's |

## Servers

Both are Python 3 programs that run under systemd. The `server/deploy/` folder has example settings (`config.example.json`, `news-config.example.json`), the systemd units and the scripts that copy them into a Proxmox LXC container (`HOST=<proxmox host> CT=<container> sh server/deploy/posa.sh`, and `posa-news.sh`). Put them behind HTTPS: the plugin only talks to `https://` addresses and checks the certificate.

- **Magic Lens** (`server/magic_lens`) uses only the standard library: `python3 -m magic_lens --config /etc/magic-lens/config.json`. It answers with Claude Code, the Anthropic API or an OpenAI-compatible API (`engine` in the settings).
- **News** (`server/news`) needs `server/news/requirements.txt`: `python3 -m news --config /etc/news/config.json`.

## Tests

From the repository's root:

```sh
for t in prove/prova-*.lua; do luajit "$t" || echo "FAIL $t"; done   # the plugin
cd server && python3 -m unittest discover -s tests -t .             # the servers
```

The plugin's tests run with LuaJIT off the reader, against a stand-in for KOReader (`prove/finto-koreader.lua`).

## Licence

MIT, see `LICENSE`. The plugin started from [PocketBook UI](https://github.com/cooperaj/pbui.koplugin) by Adam Buntain-Cooper (MIT). `launchers/koreader.app` is KOReader's launcher, changed (AGPL-3.0). The firmware's icons are read from the reader's own theme while the plugin runs. None of them are in this repository.
