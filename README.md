# pocketbook-suite

KOReader on a PocketBook, made to look and behave like the PocketBook's own reader. Three
parts:

- **`pockobook.koplugin/`**: the KOReader plugin **PocKoBook**. It puts the PocketBook's
  reader menu, book screens, panel and keyboard over KOReader's reading view, and keeps the
  PocketBook's library, dark mode and G-sensor in step with KOReader. It also adds three apps
  for the home screen (Stats, Quotes, News) and **Magic Lens**, a recap of the book so far
  with its characters, places and themes, written by an AI. Each part has its own switch.
- **`patches/`**: four small KOReader user patches that work alongside the plugin.
- **`server/`**: the two optional home servers the plugin can talk to: **Magic Lens**
  (`server/magic_lens`), which writes the recaps, and **News** (`server/news`), which builds
  a daily newspaper edition from RSS feeds for the News app.

Tested only on a **PocketBook Era Lite (PB710)**, firmware 6.11, with **KOReader
v2026.07.1**. Other PocketBook models may work. That hasn't been tried.

## What it changes outside KOReader

Some switches write to the PocketBook's own files. They are all on by default and listed in
`pockobook.koplugin/pockobook/features.lua`:

- `home_sync`, `reader_position_sync`, `favorite_sync`, `finished_sync`: update the open
  book's row in the firmware's library database (`system/explorer-3/explorer-3.db`), so
  the home screen shows it and the stock reader opens where KOReader left off.
- `power_logos`: writes the last book's cover as the picture shown when the reader is off
  (`system/logo/bookcover`).

Turn them off (set them to `false`) if you'd rather KOReader didn't touch those files.

## Install

With the reader connected over USB (it mounts as a FAT volume, the device's `/mnt/ext1`):

1. **The plugin:** copy `pockobook.koplugin/` to `applications/koreader/plugins/`.
2. **The patches** (optional): copy the files you want from `patches/` to
   `applications/koreader/patches/`. `2-pockobook-cambio-libro.lua` also needs
   `launchers/koreader.app` in place of `applications/koreader.app`: one without the other
   does nothing.
3. **The apps** (optional): copy `launchers/Stats.app`, `Quotes.app` and `News.app` to
   `applications/`. The firmware lists them among the applications.
4. **Settings** (optional): `examples/pockobook-replay.lua` (Magic Lens) and
   `examples/pockobook-news.lua` (News) go in `applications/koreader/settings/`, with your
   own address, key or token. Use the `.lua` extension, never `.txt`: the PocketBook library
   lists every `.txt` file as a book.

Close KOReader before you copy, then power the reader off and on (a real shutdown).

## Using it

- A tap in the middle of the page opens the reader menu. Double-tap anywhere also opens it.
- KOReader's own settings are behind the menu's **KOReader** button. In this version, a tap
  at the top of the page no longer opens KOReader's top menu (switch `no_top_menu_tap`).
- Swipe down from the top of the page to open the PocketBook's panel.
- The font tab in the bottom menu lists the fonts you have installed, among KOReader's own
  (Noto, Free, Nimbus) and the firmware's.

## Servers

Both are Python 3 programs that run under systemd. The `server/deploy/` folder has example
settings (`config.example.json`, `news-config.example.json`), the systemd units and the
scripts that copy them into a Proxmox LXC container
(`HOST=<proxmox host> CT=<container> sh server/deploy/posa.sh`, and `posa-news.sh`). Put
them behind HTTPS: the plugin only talks to `https://` addresses and checks the certificate.

- **Magic Lens** uses only the standard library:
  `python3 -m magic_lens --config /etc/magic-lens/config.json`. It answers with Claude Code,
  the Anthropic API or an OpenAI-compatible API (`engine` in the settings). The plugin can
  also call Anthropic or an OpenAI-compatible API directly, with no server.
- **News** needs `server/news/requirements.txt`:
  `python3 -m news --config /etc/news/config.json`.

The book's text is sent to the AI you configure, and nowhere else.

## Tests

From the repository's root:

```sh
for t in prove/prova-*.lua; do luajit "$t" || echo "FAIL $t"; done   # the plugin
cd server && python3 -m unittest discover -s tests -t .             # the servers
```

The plugin's tests run with LuaJIT off the reader, against a stand-in for KOReader
(`prove/finto-koreader.lua`).

## Licence

MIT, see `LICENSE`. The plugin started from
[PocketBook UI](https://github.com/cooperaj/pbui.koplugin) by Adam Buntain-Cooper (MIT).
`launchers/koreader.app` is KOReader's launcher, changed (AGPL-3.0). The firmware's icons are
read from the reader's own theme while the plugin runs. None of them are in this repository.
