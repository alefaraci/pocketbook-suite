-- PocKoBook: the Magic Lens settings, an example WITHOUT keys.
-- On the reader it is copied, over USB, as applications/koreader/settings/pockobook-replay.lua
-- (a .lua, never a .txt: the PocketBook's library takes every .txt for a book).
-- The key is pasted on the reader by whoever uses it; it never goes in a repository.
-- Without this file the Magic Lens button opens its screen, which says what is missing.

return {
    -- "server": your own Magic Lens server (server/magic_lens; the "server" line and, if
    --           you want, "fallback" are used).
    -- "anthropic": Anthropic's API, with a key from the Console.
    -- "openai": an OpenAI-compatible service (chat completions), for example Gemini.
    mode = "server",

    -- Your server: https:// only. The token is the one in the server's own settings.
    -- Optional: "name", who answers behind the server, for the messages on screen (by
    -- default "Claude Code"); "model" and "effort", what Claude Code is asked to use (by
    -- default "claude-sonnet-5-5" and "medium"; the efforts: low, medium, high, xhigh, max).
    -- Model and effort can also be chosen on the reader, in Settings › Magic Lens: what is
    -- chosen there wins over these lines.
    server = { url = "https://magic-lens.example", token = "PASTE-THE-TOKEN-HERE", name = "Claude Code" },

    -- Optional: when the server doesn't answer, the plugin asks whether to use the direct
    -- mode below instead ("anthropic" or "openai"). Without it, an error and Retry.
    fallback = "openai",

    -- The direct mode's lines (also when the mode is "anthropic" or "openai").
    -- Gemini, through Google's OpenAI-compatible endpoint:
    endpoint = "https://generativelanguage.googleapis.com/v1beta/openai",
    model = "gemini-3.5-flash-lite",   -- can also be chosen on the reader, in Settings › Magic Lens
    key = "PASTE-THE-KEY-HERE",

    -- With Anthropic, instead of the three lines above (endpoint and model may be left out:
    -- by default https://api.anthropic.com/v1 and claude-opus-5-5):
    -- fallback = "anthropic",   (or mode = "anthropic" to use it alone)
    -- key = "PASTE-THE-KEY-HERE",
    -- model = "claude-opus-5-5",

    max_chars = 300000,   -- the most text sent (from 2000 to 2000000 characters)
    -- Seconds to wait for the answer in the direct mode and in the fallback. In server mode
    -- it doesn't count: there each call waits at most 30 seconds and the whole wait at most
    -- 15 minutes.
    timeout = 180,
    language = nil,       -- to force the language, for example "Italian"; by default the text's
}
