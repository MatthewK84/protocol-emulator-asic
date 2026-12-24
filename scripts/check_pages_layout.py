#!/usr/bin/env python3
"""Assert Overview metric cards and topbar buttons do not clip."""

from __future__ import annotations

import argparse
import sys

VIEWPORTS = [
    (390, 844),
    (768, 900),
    (1280, 800),
    (1440, 900),
    (1920, 1080),
]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", default="http://127.0.0.1:8080/")
    args = parser.parse_args()

    try:
        from playwright.sync_api import sync_playwright
    except ImportError:
        print("playwright is required for layout checks", file=sys.stderr)
        return 2

    failures: list[str] = []
    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True)
        for width, height in VIEWPORTS:
            page = browser.new_page(viewport={"width": width, "height": height})
            page.goto(args.url + "#overview", wait_until="networkidle")
            page.wait_for_timeout(150)
            result = page.evaluate(
                """() => {
                  const cards = [...document.querySelectorAll('#overview-metrics .metric')];
                  const buttons = [...document.querySelectorAll('.topbar .btn, .topbar a.btn')];
                  const cardFails = [];
                  cards.forEach((card, i) => {
                    const value = card.querySelector('.v');
                    const sub = card.querySelector('.s');
                    if (card.scrollWidth > card.clientWidth) {
                      cardFails.push('card ' + i + ' scrollWidth ' + card.scrollWidth + ' > clientWidth ' + card.clientWidth);
                    }
                    if (value && value.scrollWidth > value.clientWidth) {
                      cardFails.push('value ' + i + ' "' + value.textContent + '" clipped');
                    }
                    if (sub && sub.scrollWidth > sub.clientWidth) {
                      cardFails.push('sub ' + i + ' "' + sub.textContent + '" clipped');
                    }
                  });
                  const buttonFails = [];
                  buttons.forEach((btn) => {
                    if (btn.scrollWidth > btn.clientWidth) {
                      buttonFails.push((btn.textContent || '').trim() + ' clipped');
                    }
                  });
                  return {
                    cards: cards.length,
                    buttons: buttons.length,
                    pageOverflow: document.documentElement.scrollWidth > window.innerWidth,
                    cardFails,
                    buttonFails
                  };
                }"""
            )
            label = f"{width}x{height}"
            if result["cards"] != 6:
                failures.append(f"{label}: expected 6 metric cards, got {result['cards']}")
            if result["pageOverflow"]:
                failures.append(f"{label}: page horizontal overflow")
            for item in result["cardFails"] + result["buttonFails"]:
                failures.append(f"{label}: {item}")
            print(
                f"{label}: cards={result['cards']} buttons={result['buttons']} "
                f"cardFails={len(result['cardFails'])} buttonFails={len(result['buttonFails'])}"
            )
            page.close()
        browser.close()

    if failures:
        print("layout check failed:")
        for item in failures:
            print(" ", item)
        return 1
    print("layout check passed: no metric or topbar clipping")
    return 0


if __name__ == "__main__":
    sys.exit(main())
