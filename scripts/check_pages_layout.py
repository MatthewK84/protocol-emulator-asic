#!/usr/bin/env python3
# SPDX-FileCopyrightText: © 2026 Matthew Kolakowski
# SPDX-License-Identifier: Apache-2.0
"""Open the built site in a browser, use the front page, and look for clipped or broken parts.

Build and serve the site first:
    python3 scripts/build_pages.py --out _site
    python3 -m http.server --directory _site 8080
"""

from __future__ import annotations

import argparse
import sys

from playwright.sync_api import Browser, Error, Page, sync_playwright

VIEWPORTS = ((390, 844), (768, 900), (1280, 800), (1440, 900), (1920, 1080))
CLIPPED = """() => {
  const nodes = [...document.querySelectorAll('button, .btn, .cta, .stats strong, .metric .v, .metric .s')];
  const bad = nodes.filter((n) => n.offsetParent !== null && n.scrollWidth > n.clientWidth + 1);
  return bad.map((n) => `"${n.textContent.trim()}" is clipped`);
}"""


def overflow(page: Page) -> list[str]:
    wide = page.evaluate("document.documentElement.scrollWidth > window.innerWidth")
    return (["the page scrolls sideways"] if wide else []) + list(page.evaluate(CLIPPED))


def use_guard(page: Page) -> list[str]:
    """Play the good order to its end, and step through the bad one."""
    found = []
    page.get_by_role("button", name="Price 10,500").click()
    page.wait_for_function("document.querySelector('#guard-verdict').textContent !== 'In progress'", timeout=30_000)
    if page.locator("#guard-verdict").inner_text() != "Passed":
        found.append("the good order did not pass")
    page.get_by_role("button", name="Price 10,501").click()
    page.get_by_role("button", name="Pause").click()
    for _ in range(12):
        page.get_by_role("button", name="Next field").click()
    if page.locator("#guard-verdict").inner_text() != "Blocked":
        found.append("the bad order was not blocked")
    return found


def use_protocols(page: Page) -> list[str]:
    """Open every recording, good and with the mistake."""
    found = []
    rows = page.locator("#protocol-rows th button")
    for i in range(rows.count()):
        rows.nth(i).click()
        name = rows.nth(i).inner_text()
        if page.locator(".recording .wrong").count() != 0:
            found.append(f"{name}: the good recording has a wrong reading")
        page.get_by_role("button", name="With one mistake").click()
        if page.locator(".recording .wire").count() == 0:
            found.append(f"{name}: no waveform")
        page.get_by_role("button", name="Zoom in").click()
    return found


def use_board(page: Page) -> list[str]:
    """Jump to every part of the recording from the real board."""
    jumps = page.locator("#board-jumps button")
    places = []
    for i in range(jumps.count()):
        jumps.nth(i).click()
        places.append(page.locator("#board-wave .scroll").evaluate("node => node.scrollLeft"))
    found = [] if len(places) == 4 and places == sorted(set(places)) else [f"board recording jumps to {places}"]
    if page.locator("#board-wave .wrong").count() != 0:
        found.append("the board recording has a wrong reading")
    return found


def use_chip(page: Page) -> list[str]:
    found = []
    blocks = page.locator("#die-blocks button")
    for i in range(blocks.count()):
        blocks.nth(i).click()
        if page.locator("#die-detail h3").first.inner_text() != blocks.nth(i).inner_text():
            found.append(f"block {i} shows the wrong text")
    page.locator("#die").click(position={"x": 20, "y": page.locator("#die").bounding_box()["height"] - 10})
    if page.locator("#die-detail h3").first.inner_text() != "Program SRAM":
        found.append("a click on the first memory does not choose it")
    return found


def check(browser: Browser, url: str, size: tuple[int, int]) -> list[str]:
    page = browser.new_page(viewport={"width": size[0], "height": size[1]})
    errors: list[str] = []
    page.on("pageerror", lambda error: errors.append(f"script error: {error}"))
    page.goto(f"{url}datasheet/", wait_until="networkidle")
    found = [f"datasheet: {item}" for item in overflow(page)]
    page.goto(url, wait_until="networkidle")
    found += overflow(page)
    if page.locator("#load-error").is_visible():
        found.append(page.locator("#load-error").inner_text())
    if size == VIEWPORTS[0] or size == VIEWPORTS[2]:
        found += use_guard(page) + use_protocols(page) + use_board(page) + use_chip(page) + overflow(page)
    page.locator("#theme").click()
    if page.locator("html").get_attribute("data-theme") != "light":
        found.append("the theme button does nothing")
    page.close()
    return [f"{size[0]}x{size[1]}: {item}" for item in found + errors]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", default="http://127.0.0.1:8080/")
    parser.add_argument("--browser", help="path of the Chromium to use")
    args = parser.parse_args()
    try:
        with sync_playwright() as play:
            browser = play.chromium.launch(executable_path=args.browser)
            failures = [item for size in VIEWPORTS for item in check(browser, args.url, size)]
            browser.close()
    except Error as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    for item in failures:
        print(f"FAIL {item}")
    print("site check failed" if failures else f"site check passed at {len(VIEWPORTS)} sizes")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
