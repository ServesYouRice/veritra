#!/usr/bin/env python3
"""Rewrites the `vap1_slack` section of testing/vectors/c7-ordering-v2.json:
the VAP1 size of a C7 record message (`history_change`) that carries a
compact record, and the slack left in its 256-byte VAP1 step
(docs/designs/C7-channel-history.md). Standard library only;
`python3 testing/vectors/c7-ordering-slack.py` rewrites the same file.

Version 2 (D145, ABI 29): the compact record is record version 2, 4706
bytes with its 4627-byte ML-DSA-87 signature (version 1 was 143 bytes and
fit the 512-byte step). The rest of the file (ordering rows, implicit
genesis, windows, sequence cap) is symbolic and unchanged from version 1.
"""
import base64
import json
import os

COMPACT_BYTES = 1 + 4 + 32 + 1 + 1 + 8 + 32 + 4627
MOVE_WRAP_BYTES = 128

path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "c7-ordering-v2.json")
with open(path, encoding="utf-8") as handle:
    vector = json.load(handle)
slack = vector["vap1_slack"]


def case(name, compact_bytes, extra=None):
    # The app's inner JSON, same key order, standard base64 with no break.
    encoded = base64.b64encode(bytes(compact_bytes)).decode()
    inner = json.dumps({
        "v": 2,
        "type": "history_change",
        "conversation_id": slack["conversation_id"],
        "sender_device_id": slack["sender_device_id"],
        "action_id": slack["action_id"],
        "channel_id": slack["channel_id"],
        "hidden": True,
        "body": {"r": encoded},
    }, separators=(",", ":"))
    framed = len(inner) + 8  # "VAP1" | u32 length | inner
    vap1 = -(-framed // 256) * 256
    out = {"name": name, "compact_bytes": compact_bytes}
    if extra:
        out.update(extra)
    out.update({"inner_json_bytes": len(inner), "framed_bytes": framed,
                "vap1_bytes": vap1, "slack": vap1 - framed})
    return out


slack["cases"] = [
    case("compact record", COMPACT_BYTES),
    case("move with a 36-byte close group id",
         COMPACT_BYTES + 2 + 36 + MOVE_WRAP_BYTES, {"close_group_id_bytes": 36}),
]
vector["version"] = 2
note = (" Version 2 (D145): the vap1_slack cases are for record version 2 "
        "(a 4627-byte ML-DSA-87 signature), written by c7-ordering-slack.py; "
        "the rest is unchanged from version 1.")
if note not in vector["description"]:
    vector["description"] += note
with open(path, "w", encoding="utf-8") as handle:
    json.dump(vector, handle, indent=2)
    handle.write("\n")
