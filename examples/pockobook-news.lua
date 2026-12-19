-- PocKoBook: the News app's settings, an example WITHOUT the real address or token.
-- On the reader it is copied, over USB, as applications/koreader/settings/pockobook-news.lua
-- (a .lua, never a .txt: the PocketBook's library takes every .txt for a book).
-- The app only reads it and never writes it, nor shows or logs what is in it.
-- The real address and token are pasted by whoever uses it; they never go in this repository.

return {
    -- The home server's address: https:// only (its certificate is checked)
    url = "https://news.example",
    -- The server's token, as the server's own settings have it
    token = "finto-token-da-sostituire",
}
