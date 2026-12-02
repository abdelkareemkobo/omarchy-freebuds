from collections import deque
from concurrent.futures import ThreadPoolExecutor
import unittest
from unittest.mock import Mock, patch

from freebuds import (
    BATTERY,
    EVENT_DRAIN_MAX_READS,
    EVENT_DRAIN_TIMEOUT,
    WRITE_MODE,
    ControlLink,
    frame,
    read_battery,
)


WORN = frame(b"\x2b\x25", b"\x01\x01\x01\x02\x01\x01")


class DrainTests(unittest.TestCase):
    def test_sustained_events_yield_to_queued_battery_and_control_requests(self):
        connection = Mock()
        connection.recv.side_effect = [WORN] * EVENT_DRAIN_MAX_READS
        replies = {
            BATTERY: frame(BATTERY, b"\x02\x01\x50"),
            WRITE_MODE: frame(WRITE_MODE, b"\x01\x02\x01\x00"),
        }

        def answer_request(packet):
            connection.recv.side_effect = [replies[packet[4:6]]]

        connection.sendall.side_effect = answer_request
        wear_event = Mock()
        link = ControlLink(connection, wear_event)
        with (
            patch("freebuds.select", return_value=([connection], [], [])),
            patch("freebuds.time", Mock(monotonic=Mock(return_value=1))),
            ThreadPoolExecutor(max_workers=1) as worker,
        ):
            drain = worker.submit(link.drain)
            battery = worker.submit(read_battery, link)
            control = worker.submit(link.request, WRITE_MODE, b"\x01\x02\x01\x00")
            drain.result(timeout=1)
            self.assertEqual(battery.result(timeout=1), {"left": {"percent": 80, "charging": False}})
            self.assertEqual(control.result(timeout=1), {1: b"\x01\x00"})
        self.assertEqual(wear_event.call_count, EVENT_DRAIN_MAX_READS)
        self.assertEqual(connection.recv.call_count, EVENT_DRAIN_MAX_READS + 2)

    def test_partial_frame_survives_across_drain_batches(self):
        connection = Mock()
        chunks = deque([WORN] * (EVENT_DRAIN_MAX_READS - 1) + [WORN[:4], WORN[4:]])
        connection.recv.side_effect = lambda _size: chunks.popleft()
        wear_event = Mock()
        link = ControlLink(connection, wear_event)
        with (
            patch("freebuds.select", side_effect=lambda readers, *_: (readers if chunks else [], [], [])),
            patch("freebuds.time", Mock(monotonic=Mock(return_value=1))),
        ):
            link.drain()
            self.assertEqual(wear_event.call_count, EVENT_DRAIN_MAX_READS - 1)
            self.assertEqual(link.buffer, WORN[:4])
            link.drain()
        self.assertEqual(wear_event.call_count, EVENT_DRAIN_MAX_READS)
        self.assertFalse(link.buffer)

    def test_receive_uses_only_the_remaining_deadline(self):
        connection = Mock()
        connection.recv.return_value = WORN
        clock = Mock(monotonic=Mock(side_effect=[1, 1.02, 1 + EVENT_DRAIN_TIMEOUT]))
        with (
            patch("freebuds.select", return_value=([connection], [], [])),
            patch("freebuds.time", clock),
        ):
            ControlLink(connection).drain()
        connection.recv.assert_called_once_with(1024)
        self.assertAlmostEqual(connection.settimeout.call_args.args[0], EVENT_DRAIN_TIMEOUT - 0.02)

    def test_receive_timeout_keeps_the_stream_but_eof_is_an_error(self):
        connection = Mock()
        connection.recv.side_effect = [TimeoutError, b""]
        link = ControlLink(connection)
        with patch("freebuds.select", return_value=([connection], [], [])):
            link.drain()
            with self.assertRaisesRegex(OSError, "closed the control connection"):
                link.drain()


if __name__ == "__main__":
    unittest.main()
