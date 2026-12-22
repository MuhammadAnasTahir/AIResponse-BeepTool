import json
from datetime import datetime, timezone
from pathlib import Path
import sqlite3
import tempfile
import unittest
import wave

from desktop import ChatActivity, CodexTurns, ConversationUpdates, NativeChat, HANDLERS, WAV, route_path


def row(kind, **payload):
    return (json.dumps({"type": kind, "payload": payload}) + "\n").encode()


class DesktopTests(unittest.TestCase):
    def test_hidden_chat_can_finish_between_busy_samples(self):
        activity = ChatActivity()
        row = {"window": 7, "classic": False, "busy": False, "replies": 3}
        self.assertFalse(activity.update([row], "/c/chat", set()))
        row["replies"] += 1
        self.assertEqual(activity.update([row], "/c/chat", set()), {(7, "/c/chat")})
        self.assertFalse(activity.update([row], "/c/chat", set()))
        self.assertFalse(activity.update([row], "/c/second", set()))
        self.assertEqual(activity.update([], "/local/task", {"second"}), {(7, "/c/second")})

    def test_route_formats_from_native_app(self):
        route = "/local/task"
        for value in (route, {"route": route, "row": {"sidebarThreadLocationId": "task"}}):
            self.assertEqual(route_path(value), route)
        self.assertEqual(route_path({"route": None}), "")

    def test_hidden_native_update_while_outlook_is_in_front(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            day = root / datetime.now().strftime("%Y/%m/%d")
            day.mkdir(parents=True)
            path = day / "codex-desktop-renderer.log"
            listener = ConversationUpdates(root)
            stamp = datetime.now(timezone.utc).isoformat().encode()
            event = (stamp + b" info" + listener.marker +
                     b"asyncStatus=null conversationId=test currentNodeApplied=true mappingSize=19 "
                     b"reason=explicit_update rendererWindowFocused=false rendererWindowVisible=false "
                     b"snapshotMappingSize=15 statusAfter=idle statusBefore=idle\n")
            path.write_bytes(event.replace(stamp, b"2001-01-01T00:00:00Z") +
                             event.replace(b"explicit_update", b"missed_messages") +
                             event.replace(b"mappingSize=19", b"mappingSize=15") + event[:-1])
            self.assertFalse(list(listener.poll()))
            with path.open("ab") as out:
                out.write(b"\n" + event)
            self.assertEqual(list(listener.poll()), ["test"])
            self.assertFalse(list(listener.poll()))

    def test_chat_to_codex_switch_is_not_itself_a_completion(self):
        activity = ChatActivity()
        busy = [{"window": 7, "classic": False, "busy": True}]
        ready = [{"window": 7, "classic": False, "busy": False}]
        self.assertFalse(activity.update(busy, "/c/chat-a", set()))
        self.assertFalse(activity.update(ready, "/local/task", set()))
        self.assertEqual(activity.update(ready, "/local/task", {"chat-a"}), {(7, "/c/chat-a")})
        self.assertFalse(activity.update(ready, "/local/task", {"chat-a"}))

    def test_native_visible_chat_controls_and_unread_agree(self):
        activity = ChatActivity()
        busy = [{"window": 8, "classic": False, "busy": True}]
        ready = [{"window": 8, "classic": False, "busy": False}]
        self.assertFalse(activity.update(busy, "/c/chat-b", set()))
        self.assertEqual(activity.update(ready, "/c/chat-b", {"chat-b"}), {(8, "/c/chat-b")})
        self.assertFalse(activity.update(ready, "/c/chat-b", {"chat-b"}))

    def test_partial_duplicate_and_independent_turns(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "rollout-existing.jsonl"
            meta = row("session_meta", source="vscode", originator="Codex Desktop")
            end = row("event_msg", type="task_complete", turn_id="first")
            path.write_bytes(meta + end)
            listener = CodexTurns(root)
            self.assertEqual(list(listener.poll()), [])
            with path.open("ab") as stream:
                stream.write(end[:-1])
            self.assertEqual(list(listener.poll()), [])
            with path.open("ab") as stream:
                stream.write(b"\n" + end + row("event_msg", type="task_complete", turn_id="second"))
            (root / "rollout-helper.jsonl").write_bytes(
                row("session_meta", source={"subagent": {}}, originator="Codex Desktop") + end)
            self.assertEqual([turn for turn, _ in listener.poll()], ["first", "second"])
            self.assertEqual(list(listener.poll()), [])

    def test_native_notification_filters_and_baseline(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "notifications.db"
            db = sqlite3.connect(path)
            try:
                db.executescript("""
                    CREATE TABLE NotificationHandler(RecordId, PrimaryId);
                    CREATE TABLE Notification(Id, HandlerId, ArrivalTime, Payload, Type);
                    INSERT INTO NotificationHandler VALUES (2,'other.app');
                """)
                db.execute("INSERT INTO NotificationHandler VALUES (1,?)", (HANDLERS[0],))
                listener = NativeChat(path)
                ready = "<toast><text>Your response is ready</text></toast>"
                for ident, handler, offset, body in [(1,1,-1,ready),(2,2,1,ready),
                                                    (3,1,2,"<toast>Update available</toast>"),
                                                    (4,1,3,ready)]:
                    db.execute("INSERT INTO Notification VALUES (?,?,?,?,'toast')",
                               (ident,handler,listener.after + offset,body))
                db.commit()
                self.assertEqual(listener.poll(), ["ChatGPT"])
                self.assertEqual(listener.poll(), [])
            finally:
                db.close()

    def test_audio(self):
        with wave.open(str(WAV), "rb") as sound:
            self.assertEqual(sound.getnframes(), 4 * sound.getframerate())
            self.assertTrue(any(sound.readframes(sound.getnframes())))


if __name__ == "__main__":
    unittest.main()
