"""python3 -m news --config PATH

A start-up failure exits with 2 and one line that names what failed, never a path, an address
or the token. SIGTERM (systemd's stop) and Ctrl-C stop serving and close the jobs; a job in
flight is waited for a while, not interrupted (jobs.Jobs.close), and so is a saved link being
worked. Without the folder of the saved articles the service starts all the same, for the news.

The log is the service's own lines, from INFO up. The libraries that read the pages write
addresses and pieces of text in theirs: those are not passed on.
"""
import argparse
import errno
import logging
import signal
import sys

from . import app, config as settings, sources_page, jobs, pipeline, saved, store

log = logging.getLogger("news")  # not __name__: run with -m, that is "__main__"


# The libraries that read pages and log what they find in them (addresses, text)
SILENCED = ("trafilatura", "htmldate", "courlan")


class _Stop(BaseException):
    """SIGTERM, raised in the main thread to end serve_forever. Not an Exception: the
    server takes any Exception raised while it handles a connection for that request's
    failure and goes on serving."""


def _stop(signum, frame):
    raise _Stop()


def _why(e):
    """What went wrong, by the error's code or class: never its text, which can hold a path."""
    return errno.errorcode.get(getattr(e, "errno", None)) or type(e).__name__


def _fail(message):
    print("news: " + message, file=sys.stderr)
    return 2


def _logging():
    """Where the log goes (standard error, for the journal) and what goes there: the
    service's lines from INFO, anybody else's from WARNING, and nothing from SILENCED."""
    logging.basicConfig(stream=sys.stderr, level=logging.WARNING,
                        format="%(levelname)s %(name)s: %(message)s")
    log.setLevel(logging.INFO)
    for name in SILENCED:
        logging.getLogger(name).setLevel(logging.CRITICAL)


def main(argv=None):
    parser = argparse.ArgumentParser(prog="news")
    parser.add_argument("--config", required=True)
    args = parser.parse_args(argv)
    _logging()
    try:
        config = settings.load_config(args.config)
    except settings.ConfigError as e:  # names the field, never its value
        return _fail(str(e))
    unknown, others = settings.unknown(config)
    if unknown or others:  # a misspelt name: the setting it meant has its default
        log.warning("settings that are not known, and not used: %s",
                    ", ".join(unknown + ["%d more" % others] * bool(others)))
    try:
        data = store.Store(config["data_dir"])
    except (OSError, ValueError) as e:
        return _fail("cannot open the data folder (%s)" % _why(e))
    try:
        prompts = pipeline.load_prompts(config["prompts_dir"])
    except (OSError, ValueError) as e:  # ValueError: not UTF-8
        return _fail("cannot read the prompts (%s)" % _why(e))
    # The port before the jobs: with the port in use no scheduled job starts, only to be cut
    # short when the service gives up (and again at each restart).
    try:
        page = sources_page.SourcesPage(
            config, data.sources_path,
            last_failures=lambda: data.state_get().get("source_failures"))
        server = app.make_server(config, None, data, page)
    except (OSError, OverflowError, ValueError) as e:
        return _fail("cannot listen on port %d (%s)" % (config["port"], _why(e)))
    try:
        server.jobs = jobs.Jobs(config, data, prompts)
    except Exception as e:
        server.server_close()
        return _fail("cannot start the jobs (%s)" % type(e).__name__)
    try:
        server.saved = saved.Saved(config, prompts)
    except Exception as e:  # the news do not need it
        log.error("the saved articles cannot be used: %s", type(e).__name__)

    try:
        signal.signal(signal.SIGTERM, _stop)
        log.info("listening on port %d", server.server_address[1])
        server.serve_forever()
    except (KeyboardInterrupt, _Stop):
        pass
    finally:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)  # a second one must not cut the close
        server.server_close()
        if server.saved is not None:  # first: no link fails while a job is waited for
            server.saved.close()
        server.jobs.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
