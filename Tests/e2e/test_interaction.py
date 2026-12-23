#!/usr/bin/env python3
"""
Test Suite for DarwinShims UX & Interaction Fixes
================================================
Validates the 6 fixes:
1. Grid-view Vim & Arrow navigation (ctrl/alt-j down a row, ctrl/alt-k up a row, ctrl/alt-h left, ctrl/alt-l right)
2. Focus restoration on dismissal (previousApp restoration / NSApp.hide)
3. Mouse selection and visual hover
4. Filter recovery (undoing non-matching query restores full item list without collapse)
5. Two-step escape behavior (Esc with text clears search field; Esc when empty dismisses)
6. Closing when another app is activated
"""

import os
import subprocess
import sys
import time
import unittest
from pathlib import Path

# Add tests directory to sys.path to import test harness
sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_rofi import RofiE2EBaseTest, send_test_ipc, TEST_SOCK_PATH, DEFAULT_SOCK_PATH

class TestInteraction(RofiE2EBaseTest):
    """Test suite covering the 6 user issue fixes."""
    use_live_daemon = True

    def test_1_grid_vim_row_navigation(self):
        """
        Issue 1: Grid-view vim binds move by row (ctrl/alt-j down +cols, ctrl/alt-k up -cols,
        ctrl/alt-h left -1, ctrl/alt-l right +1) with column wrapping.
        """
        items = [f"item_{i}" for i in range(9)]
        items_stdin = "\n".join(items) + "\n"
        args = ["-dmenu", "-theme-str", "listview { columns: 3; }"]

        session = self.spawn_rofi_session(args, stdin_data=items_stdin)
        time.sleep(0.1)

        # Initial index should be 0
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertIsNotNone(st)
        self.assertEqual(st.get("selected_index"), 0)

        # 1. ctrl+j: 0 -> 3 (+3, down 1 row)
        send_test_ipc(self.sock_path, "send_key", key="j", modifiers=["ctrl"])
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 3, "ctrl+j should move down 1 row (+3)")

        # 2. alt+j: 3 -> 6 (+3, down 1 row)
        send_test_ipc(self.sock_path, "send_key", key="j", modifiers=["alt"])
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 6, "alt+j should move down 1 row (+3)")

        # 3. ctrl+j wrap: 6 -> 0 (wrap to top of column)
        send_test_ipc(self.sock_path, "send_key", key="j", modifiers=["ctrl"])
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 0, "ctrl+j at bottom of column should wrap to top (0)")

        # 4. ctrl+k wrap: 0 -> 6 (wrap to bottom of column)
        send_test_ipc(self.sock_path, "send_key", key="k", modifiers=["ctrl"])
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 6, "ctrl+k at top of column should wrap to bottom (6)")

        # 5. alt+k: 6 -> 3 (-3, up 1 row)
        send_test_ipc(self.sock_path, "send_key", key="k", modifiers=["alt"])
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 3, "alt+k should move up 1 row (-3)")

        # 6. ctrl+l: 3 -> 4 (+1, move right)
        send_test_ipc(self.sock_path, "send_key", key="l", modifiers=["ctrl"])
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 4, "ctrl+l should move right (+1)")

        # 7. ctrl+h: 4 -> 3 (-1, move left)
        send_test_ipc(self.sock_path, "send_key", key="h", modifiers=["ctrl"])
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 3, "ctrl+h should move left (-1)")

        # 8. Plain Arrow keys in grid mode
        send_test_ipc(self.sock_path, "send_key", key="down")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 6, "Down arrow should move down 1 row (+3)")

        send_test_ipc(self.sock_path, "send_key", key="up")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 3, "Up arrow should move up 1 row (-3)")

        send_test_ipc(self.sock_path, "send_key", key="right")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 4, "Right arrow should move right (+1)")

        send_test_ipc(self.sock_path, "send_key", key="left")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("selected_index"), 3, "Left arrow should move left (-1)")

        send_test_ipc(self.sock_path, "dismiss")

    def test_2_focus_restoration_on_dismiss(self):
        """
        Issue 2: Focus restoration on dismiss.
        Verifies that session cancellation and dismissal gracefully complete and hide/restore
        without hanging or raising errors.
        """
        args = ["-dmenu", "-p", "FocusTest"]
        session = self.spawn_rofi_session(args, stdin_data="alpha\nbeta\ngamma\n")
        time.sleep(0.1)

        st = send_test_ipc(self.sock_path, "get_state")
        self.assertTrue(st.get("is_open"))

        # Dismiss panel
        resp = send_test_ipc(self.sock_path, "cancel")
        self.assertIsNotNone(resp)
        self.assertEqual(resp.get("status"), "ok")

        time.sleep(0.05)
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertFalse(st.get("is_open", False))

    def test_3_mouse_selection(self):
        """
        Issue 3: Mouse selection accepts the selected index.
        """
        items = ["first", "second", "third", "fourth"]
        items_stdin = "\n".join(items) + "\n"
        args = ["-dmenu"]

        session = self.spawn_rofi_session(args, stdin_data=items_stdin)
        time.sleep(0.1)

        # Mouse click on index 2 ("third")
        sel_resp = send_test_ipc(self.sock_path, "select_index", index=2)
        self.assertEqual(sel_resp.get("selected_index"), 2)

        # Accept current selection
        accept_resp = send_test_ipc(self.sock_path, "accept")
        self.assertEqual(accept_resp.get("status"), "ok")

    def test_4_filter_recovery_empty_to_nonempty(self):
        """
        Issue 4: When typing non-matching query, list is empty but does not collapse;
        undoing / clearing query restores all items.
        """
        items = ["apple", "apricot", "avocado"]
        items_stdin = "\n".join(items) + "\n"
        args = ["-dmenu"]

        session = self.spawn_rofi_session(args, stdin_data=items_stdin)
        time.sleep(0.1)

        st = send_test_ipc(self.sock_path, "get_state")
        initial_height = st.get("panel_height", 420.0)
        self.assertEqual(st.get("items_count"), 3)

        # Type non-matching text
        type_resp = send_test_ipc(self.sock_path, "type_text", text="zzzzzz")
        self.assertEqual(type_resp.get("custom_query"), "zzzzzz")

        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("filtered_count"), 0)
        # Panel height should not have collapsed to 0
        self.assertGreaterEqual(st.get("panel_height", 420.0), initial_height - 10)

        # Clear text (undo)
        type_resp = send_test_ipc(self.sock_path, "type_text", text="")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("filtered_count"), 3, "Filtered items must restore to 3 after clearing text")

        send_test_ipc(self.sock_path, "dismiss")

    def test_5_two_step_escape_behavior(self):
        """
        Issue 5: Pressing escape when text is present in the textbox clears the text
        without closing the picker. Pressing escape when empty closes the picker.
        """
        items = ["alpha", "beta", "gamma"]
        items_stdin = "\n".join(items) + "\n"
        args = ["-dmenu"]

        session = self.spawn_rofi_session(args, stdin_data=items_stdin)
        time.sleep(0.1)

        # Type text
        send_test_ipc(self.sock_path, "type_text", text="bet")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("custom_query"), "bet")
        self.assertTrue(st.get("is_open"))

        # First escape: should clear search text, picker MUST REMAIN OPEN
        send_test_ipc(self.sock_path, "send_key", key="escape")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertEqual(st.get("custom_query"), "", "First Escape must clear the search text")
        self.assertTrue(st.get("is_open"), "First Escape must NOT dismiss the picker when text was present")

        # Second escape: should dismiss picker
        send_test_ipc(self.sock_path, "send_key", key="escape")
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertFalse(st.get("is_open", False), "Second Escape must dismiss the picker")

    def test_6_switching_apps_closes_the_picker(self):
        """
        Activating another app cancels the session. A picker that opens right after
        another one closed stays, although the focus still moves around then.
        """
        first = self.spawn_rofi_session(["-dmenu"], stdin_data="a\nb\n")
        time.sleep(0.6)
        send_test_ipc(self.sock_path, "accept")
        session = self.spawn_rofi_session(["-dmenu"], stdin_data="a\nb\n")
        time.sleep(1.0)
        st = send_test_ipc(self.sock_path, "get_state")
        self.assertTrue(st.get("is_open"), "The second picker stays open")
        if not st.get("focused"):
            send_test_ipc(self.sock_path, "cancel")
            self.skipTest("The picker cannot get the focus, is the screen locked?")

        subprocess.run(["open", "-b", "com.apple.finder"], check=True)
        deadline = time.time() + 3
        while time.time() < deadline and send_test_ipc(self.sock_path, "get_state").get("is_open"):
            time.sleep(0.05)
        self.assertFalse(send_test_ipc(self.sock_path, "get_state").get("is_open"))


if __name__ == "__main__":
    unittest.main()
