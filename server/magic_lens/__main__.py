"""python3 -m magic_lens --config PATH"""
import argparse
import logging
import sys

from . import app, books, jobs


def main(argv=None):
    parser = argparse.ArgumentParser(prog="magic_lens")
    parser.add_argument("--config", required=True)
    args = parser.parse_args(argv)
    logging.basicConfig(stream=sys.stderr, level=logging.INFO,
                        format="%(levelname)s %(name)s: %(message)s")
    try:
        config = jobs.load_config(args.config)
        store = books.Books(config["data_dir"])
        queue = jobs.Jobs(config, store)
    except jobs.ConfigError as e:
        print("magic-lens: " + str(e), file=sys.stderr)
        return 2
    except OSError as e:  # e.g. a prompts file missing: the name of the error, not a path
        print("magic-lens: cannot start (%s)" % type(e).__name__, file=sys.stderr)
        return 2
    server = app.make_server(config, queue, store)
    logging.getLogger(__name__).info("listening on port %d, engine %s",
                                     server.server_address[1], config["engine"])
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        queue.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
