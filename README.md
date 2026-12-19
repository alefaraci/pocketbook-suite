# PocketBook Suite for KOReader

A personal suite that makes [KOReader](https://github.com/koreader/koreader) on a PocketBook look and behave like the PocketBook's own reader: the **PocKoBook** plugin, three home screen apps and two optional home servers. Its KOReader user patches are in a repository of their own, **[PocketBook.KOReader.patches](https://github.com/alefaraci/PocketBook.KOReader.patches)**.

At its core:
- **[PocketBook integration](#pocketbook-integration)** — the home screen, dark mode, G-sensor, panel, keyboard and Wi-Fi kept in step with KOReader.
- **Three home screen apps** — **[Stats](#stats)** (reading statistics), **[Quotes](#quotes)** (every book's highlights and notes) and **[News](#news)** (a daily newspaper edition, written by **Claude Code** on your own server).
- **[Magic Lens](#magic-lens)** — an AI recap of the book *so far*, with its characters, places, themes and timeline, written by **Claude Code** on your own server (or an AI API). No spoilers past your page.
- **[Reader screens](#reader-screens)** — PocketBook-style *Contents*, *Bookmarks* and *Book info* screens over KOReader's reading view, with a slim bottom bar and a bigger dog-ear.
- **[Selection popup](#selection-popup)** — one row of icons on a selection: *Highlight*, *Note*, *Wikipedia*, *Translate*, *Dictionary*, *Magic Lens*.
- **[Dictionary](#dictionary)** — the firmware's dictionary look, with Wikipedia one tap away and a *Dictionaries* screen for your vocabulary.

Every part has its own switch in [`pockobook.koplugin/pockobook/features.lua`](pockobook.koplugin/pockobook/features.lua): `true` turns it on, `false` leaves KOReader's own in its place.

>[!Important]
> **PocketBook only.** It works with the PocketBook's own firmware (its home screen, library, dark mode, panel, keyboard), so it does nothing useful on Kindle, Kobo or Android. Tested only on a **PocketBook Era Lite (PB710)**, firmware 6.11, with **KOReader v2026.07.1**. Other PocketBook models may work. That hasn't been tried.

>[!Warning]
> The plugin works best with its **[KOReader patches](https://github.com/alefaraci/PocketBook.KOReader.patches)**, a separate repository. Without them a book opens behind KOReader's *Opening file…* message and a flash of the screen, the old book shows for a moment when another is opened from the home screen, KOReader can start in the wrong dark mode, and KOReader's own menus are bigger than the plugin's screens. Install them along with the plugin.

## Install

With the reader connected over USB (it mounts as a FAT volume, the device's `/mnt/ext1`):

1. **The plugin:** unzip `pockobook.koplugin.zip` from the [latest release](https://github.com/alefaraci/pocketbook-suite/releases/latest) in `applications/koreader/plugins/` (or copy the `pockobook.koplugin/` folder of this repository there).
2. **The patches** (recommended): from **[PocketBook.KOReader.patches](https://github.com/alefaraci/PocketBook.KOReader.patches)**, as its README says.
3. **The apps** (optional): unzip `pockobook-apps.zip` from the [latest release](https://github.com/alefaraci/pocketbook-suite/releases/latest) in `applications/` (or copy `launchers/Stats.app`, `Quotes.app` and `News.app` there). The firmware lists them among the applications, and from there they can go in the home screen's dock.
4. **Settings** (optional): `examples/pockobook-replay.lua` (Magic Lens) and `examples/pockobook-news.lua` (News) go in `applications/koreader/settings/`, with your own address, key or token. Use the `.lua` extension, never `.txt`: the PocketBook library lists every `.txt` file as a book.

Close KOReader before you copy, then power the reader off and on (a real shutdown).

## Features

| Feature | Description |
| --- | --- |
| [**PocketBook integration**](#pocketbook-integration) | Home screen, dark mode, G-sensor, panel, keyboard, status bar, light, Wi-Fi |
| [**Stats**](#stats) | Home screen app: reading time, goals, streaks, a 6-month calendar and per-book statistics with a cover flow |
| [**Quotes**](#quotes) | Home screen app: every book's highlights, notes and vocabulary words, opened in the book at the note |
| [**News**](#news) | Home screen app: a daily newspaper edition, written by **Claude Code** on your own server from RSS feeds |
| [**Magic Lens**](#magic-lens) | **Recap**, **characters**, **places**, **themes** and **timeline** up to your page, by **Claude Code** on your own server (or an AI API); a card from a selected name |
| [**Reader screens**](#reader-screens) | **Contents**, **Bookmarks** and **Book info** in the firmware's style; slim bottom bar; bigger dog-ear |
| [**Selection popup**](#selection-popup) | One row of icons on a selection, instead of KOReader's menu of buttons |
| [**Dictionary**](#dictionary) | Firmware-style dictionary window, with a **Wikipedia** button and the vocabulary builder |
| [**Dictionaries screen**](#dictionaries-screen) | The vocabulary of the open book, of every book, and the lookup history |
| [**Bottom menu**](#bottom-menu) | A **font** tab and rows for alignment, headings, hyphenation, indent and paragraph spacing |

---

### PocketBook integration

| ![home](./assets/home.png) | ![reader menu](./assets/reader-menu.jpg) |
|:---:|:---:|

- **Home screen** — the book open in KOReader shows as the last one opened, with its progress. The place in an EPUB goes both ways between KOReader and the PocketBook's own reader, to the paragraph. Favourites and the *read* mark are kept the same in both. The apps sit in the dock.
- **Turned-off screen** — the cover of the last book read (choose *book cover* for both logos in the PocketBook's settings).
- **Dark mode** — KOReader's night mode follows the system's, both ways, and is drawn as the firmware's own apps are (needs `2-pocketbook-dark-mode.lua` from the [patches](https://github.com/alefaraci/PocketBook.KOReader.patches)).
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

---

### Quotes

Every book's highlights and notes in one app, like the PocketBook's own *Notes* app. The list shows the books with how many notes each has, and opens a book's notes in the order they come in the book: highlights, comments and the words added to the vocabulary. Notes can be searched, sorted, expanded, collapsed, selected several at once and deleted. **Open book** opens KOReader at that note.

| Books | Notes |
|:---:|:---:|
| ![quotes](./assets/quotes.png) | ![quotes notes](./assets/quotes-notes.png) |

---

### News

A daily newspaper on the reader. Your own [News server](#servers) reads your RSS feeds, groups the same story from several sources, and has Claude Code write each article in your language, with a photo. The app downloads the edition and shows it as a newspaper: a front page with the lead story, the sections and the news in brief, an index by section, and articles laid out in columns.

>[!Important]
> News needs **[Claude Code](https://github.com/anthropics/claude-code)** on the server, signed in with a **Claude subscription**: its token (from `claude setup-token`) goes in the server's `claude.env` as `CLAUDE_CODE_OAUTH_TOKEN`. Each edition uses the subscription's limits.

| Front page | Index |
|:---:|:---:|
| ![news](./assets/news.png) | ![news index](./assets/news-index.png) |

| <img src="./assets/news-article.png" width="400"> |
|:--:|

---

### Magic Lens

An AI companion for the book you're reading, from the reader menu's key button. It reads the book **up to your page and no further**, so it never spoils what comes next. Five tabs:

1. **Replay** — a recap of the story so far, in one paragraph.
2. **Characters** — who's who, with how often each is mentioned.
3. **Places** — where the story happens.
4. **Themes** — what the book is about so far.
5. **Timeline** — the events in order.

Tap a name for its card, with its other names, a description and its links to the other characters. Refresh it as you read on (it only sends the new pages) or delete it from the header.

**From a selection:** select a name on the page and tap the Magic Lens icon in the popup: its card opens over the page.

| Create a replay | Replay |
|:---:|:---:|
| ![create](./assets/magic-lens-create.png) | ![replay](./assets/magic-lens-replay.png) |
| **Characters** | **Places** |
| ![characters](./assets/magic-lens-characters.png) | ![places](./assets/magic-lens-places.png) |
| **Themes** | **From a selection** |
| ![themes](./assets/magic-lens-themes.png) | ![from a selection](./assets/magic-lens-xray.png) |

Magic Lens answers in one of three ways, set in `settings/pockobook-replay.lua` (see `examples/`):

- **`server`** — your own [Magic Lens server](#servers), which runs **Claude Code** with a Claude subscription (its `claude` engine, the default), or the Anthropic API or an OpenAI-compatible API;
- **`anthropic`** — Anthropic's API directly, with a key from the Console;
- **`openai`** — any OpenAI-compatible API (for example Gemini).

The model and the effort can also be chosen on the reader, in *Settings ▸ Magic Lens*.

>[!Important]
> The text of the book up to your page is sent to the AI you configure, and nowhere else. With a server, its certificate is checked before the token and the text are sent.

---

### Reader screens

A tap in the middle of the page opens the reader menu: a top bar (back, contents, title, search, KOReader's settings), its buttons (KOReader's bottom menu, *Bookmarks*, *Notes*, *Dictionaries*, *Book info*) and a page slider. A double tap anywhere on the page opens it too. From the menu, full-screen *Contents*, *Bookmarks* and *Book info* screens are made as the firmware's own: the system status bar, a header with *back*, and a list.

At the bottom of the page, a single line: a black bar as long as the chapter read, the chapter's title, the page in the chapter and the book's percentage. A bookmarked page has a bigger dog-ear.

| Book info | Contents |
|:---:|:---:|
| ![book info](./assets/book-info.png) | ![contents](./assets/contents.png) |
| **Bookmarks** | **Bookmarked page** |
| ![bookmarks](./assets/bookmarks.png) | ![dog-ear](./assets/dogear.png) |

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

| Add to vocabulary | Remove from vocabulary |
|:---:|:---:|
| ![add to vocabulary](./assets/dictionary-add.png) | ![remove from vocabulary](./assets/dictionary-remove.png) |

### Dictionaries screen

From the reader menu's *Dictionary* button: KOReader's vocabulary builder and lookup history on one screen. The filter at the top right chooses between the words from the **open book**, from **all books**, and the **history** of the words looked up. Tap a word to see its definition again.

| Vocabulary | Looked up again |
|:---:|:---:|
| ![dictionaries screen](./assets/dictionaries-screen.png) | ![lookup](./assets/dictionaries-lookup.png) |

---

### Bottom menu

KOReader's bottom menu gets one more tab, **Font**, with the fonts you have installed as buttons, serifs and sans serifs apart: KOReader's own (Noto, Free, Nimbus), the firmware's (with KOReader's *Enable system fonts*) and those added to `koreader/fonts`. The text size's tab gets rows for **Text alignment**, **Heading alignment** and **Hyphenation**, and the cog's tab rows for **First-line indent** and **Paragraph spacing**.

---

## Patches

The KOReader user patches that go with the plugin are in their own repository, **[PocketBook.KOReader.patches](https://github.com/alefaraci/PocketBook.KOReader.patches)**:

| Patch | What it does |
| --- | --- |
| `2-pocketbook-no-opening-notice.lua` | No *Opening file…* message in the middle of the screen while a book opens, and no flash when it appears |
| `2-pocketbook-book-switch.lua` | No old book on the screen when another one is opened from the home screen with KOReader running (with its changed `koreader.app`) |
| `2-pocketbook-dark-mode.lua` | KOReader starts in the PocketBook's dark mode as it is now (needs this plugin) |
| `2-pocketbook-ui-text-size.lua` | KOReader's interface text at the size of the plugin's; the Stats, Quotes and News apps use it too |

## Servers

Both are Python 3 programs that run under systemd. The `server/deploy/` folder has example settings (`config.example.json`, `news-config.example.json`), the systemd units and the scripts that copy them into a Proxmox LXC container (`HOST=<proxmox host> CT=<container> sh server/deploy/deploy-magic-lens.sh`, and `deploy-news.sh`). Put them behind HTTPS: the plugin only talks to `https://` addresses and checks the certificate.

- **Magic Lens** (`server/magic_lens`) uses only the standard library: `python3 -m magic_lens --config /etc/magic-lens/config.json`. It answers with Claude Code (`"engine": "claude"`, the default in the example settings), the Anthropic API or an OpenAI-compatible API.
- **Claude Code** runs headless, with a short list of tools and no shell, signed in with a Claude subscription's token (`claude setup-token`), kept in `/etc/magic-lens/claude.env` and `/etc/news/claude.env` as `CLAUDE_CODE_OAUTH_TOKEN` (root only, see the systemd units).
- **News** (`server/news`) needs `server/news/requirements.txt` and Claude Code: `python3 -m news --config /etc/news/config.json`.

## Tests

From the repository's root:

```sh
for t in tests/test-*.lua; do luajit "$t" || echo "FAIL $t"; done   # the plugin
cd server && python3 -m unittest discover -s tests -t .             # the servers
```

The plugin's tests run with LuaJIT off the reader, against a stand-in for KOReader (`tests/fake-koreader.lua`).

## Licence

MIT, see `LICENSE`. The plugin started from [PocketBook UI](https://github.com/cooperaj/pbui.koplugin) by Adam Buntain-Cooper (MIT). The firmware's icons are read from the reader's own theme while the plugin runs. None of them are in this repository.
