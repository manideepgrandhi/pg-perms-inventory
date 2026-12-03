#!/usr/bin/env python3
"""tests/html_check.py REPORT.html - open the report in Chrome and check the filters, the database list and the theme buttons.
Needs: python3 playwright and CHROME=/path/to/chrome (default /usr/bin/google-chrome). Exits 0 when every check passes."""
import os, sys
from pathlib import Path
from playwright.sync_api import sync_playwright

html = Path(sys.argv[1]).resolve()
fails = []
def expect(name, got, want):
    if got != want:
        fails.append(f"{name}: got {got!r}, want {want!r}")

with sync_playwright() as p:
    b = p.chromium.launch(executable_path=os.environ.get("CHROME", "/usr/bin/google-chrome"), args=["--no-sandbox", "--disable-gpu"])
    pg = b.new_page(viewport={"width": 1440, "height": 1000})
    errors = []
    pg.on("pageerror", lambda e: errors.append(str(e)))
    pg.goto(html.as_uri(), wait_until="networkidle")
    rows = lambda: pg.locator("tbody tr[data-level]:not(.hide)").count()
    total = pg.locator("tbody tr[data-level]").count()
    expect("rows at start", rows(), total)
    pg.locator('tr.dbpick[data-pick="billing"]').click()
    expect("database list click sets the Database filter", pg.locator("#f-db").input_value(), "billing")
    n_billing = rows()
    if not 0 < n_billing < total:
        fails.append(f"billing filter shows {n_billing} of {total}")
    pg.locator('tr.dbpick[data-pick="billing"]').click()
    expect("a second click clears the filter", rows(), total)
    levels = pg.eval_on_selector_all("#f-level option", "els => els.map(e => e.value)")
    expect("level filter options", levels, ["", "server", "database", "schema", "object", "default", "fdw"])
    seen = 0
    for lv in levels[1:]:
        pg.select_option("#f-level", lv)
        n = rows()
        if n == 0:
            fails.append(f"level {lv} shows no rows")
        seen += n
    expect("the levels add up to all rows", seen, total)
    pg.select_option("#f-level", "")
    pg.select_option("#f-role", "report_user")
    if not 0 < rows() < total:
        fails.append("Role filter did nothing")
    pg.select_option("#f-role", "")
    pg.fill("#f-text", "needs set role")
    if not 0 < rows() < total:
        fails.append("text filter 'needs set role' did nothing")
    pg.fill("#f-text", "")
    for theme in ("light", "dark", "auto"):
        pg.locator(f'[data-theme-btn="{theme}"]').click()
        expect(f"theme {theme}", pg.evaluate("document.documentElement.getAttribute('data-theme')"), theme)
    expect("script elements in the page (only ours)", pg.evaluate("document.querySelectorAll('script').length"), 1)
    expect("JavaScript errors", errors, [])
    b.close()
if fails:
    print("\n".join(fails)); sys.exit(1)
print("html_check: ok")
