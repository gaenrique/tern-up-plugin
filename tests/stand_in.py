"""Takes the place of every program the plugin runs in a test: writes down the command and answers as told."""
import json, os, sys

with open(os.environ["TERN_UP_TEST_LOG"], "a", encoding="utf8") as log:
    log.write(json.dumps(sys.argv[1:]) + "\n")
sys.exit(1 if os.path.basename(sys.argv[1]) in os.environ.get("TERN_UP_TEST_FAILS", "").split() else 0)
