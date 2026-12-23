"""Smoke-test the release module with Playwright's mobile profiles, without an account."""
import os
import unittest
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread

from playwright.sync_api import expect, sync_playwright


class MobileConversion(unittest.TestCase):
    def test_sample(self):
        url = os.environ.get("PAGEMINK_TEST_URL")
        if not url:
            public = Path(__file__).resolve().parents[1] / "public"
            self.assertTrue((public / "pagemink.wasm").is_file(), "Run sh web/build.sh first")
            handler = partial(SimpleHTTPRequestHandler, directory=str(public))
            server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
            self.addCleanup(server.server_close)
            Thread(target=server.serve_forever, daemon=True).start()
            self.addCleanup(server.shutdown)
            url = f"http://127.0.0.1:{server.server_port}/"

        with sync_playwright() as playwright:
            for profile in ("iPhone 15", "Pixel 7"):
                with self.subTest(profile=profile):
                    device = playwright.devices[profile].copy()
                    engine = getattr(playwright, device.pop("default_browser_type"))
                    with engine.launch() as browser:
                        page = browser.new_page(**device)
                        errors = []
                        page.on("pageerror", lambda error: errors.append(str(error)))
                        page.goto(url)
                        self.check_width(page)
                        for name in ("Try a sample", "Add to queue", "Convert all",
                                     "Preview The Night Ferry.epub"):
                            page.get_by_role("button", name=name, exact=True).tap()
                        preview = page.get_by_role("region", name="Text preview")
                        expect(preview).to_contain_text("The crossing")
                        page.get_by_role("button", name="Next chapter").tap()
                        expect(preview).to_contain_text("A lantern")
                        self.check_width(page)
                        self.assertEqual(errors, [])

    def check_width(self, page):
        root = page.locator("html")
        self.assertLessEqual(root.evaluate("el => el.scrollWidth"), page.viewport_size["width"])


if __name__ == "__main__":
    unittest.main()
