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
    # the rows come as data and are drawn 500 at a time: the counter says how many rows match the filters
    import re
    def rows():
        t = pg.locator("#inv-count").inner_text()
        m = re.match(r"(\d+) of (\d+) rows", t)
        return int(m.group(1)) if m else -1
    drawn = lambda: pg.locator("#inv-body tr[data-i]").count()
    total = pg.evaluate("PGDATA.c[0].length")
    expect("rows at start", rows(), total)
    expect("rows drawn at start (500 at a time)", drawn(), min(total, 500))
    expect("no per-row search text in the page", pg.locator("tr[data-text]").count(), 0)
    pg.locator('tr.dbpick[data-pick="billing"]').click()
    expect("database list click sets the Database filter", pg.locator("#f-db").input_value(), "billing")
    n_billing = rows()
    if not 0 < n_billing < total:
        fails.append(f"billing filter shows {n_billing} of {total}")
    expect("only billing rows are drawn", pg.evaluate("[...document.querySelectorAll('#inv-body tr[data-i]')].every(r => r.children[0].textContent === 'billing')"), True)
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
    pg.wait_for_timeout(300)
    if not 0 < rows() < total:
        fails.append("text filter 'needs set role' did nothing")
    pg.fill("#f-text", "")
    pg.wait_for_timeout(300)
    expect("clearing the search shows every row", rows(), total)
    for theme in ("light", "dark", "auto"):
        pg.locator(f'[data-theme-btn="{theme}"]').click()
        expect(f"theme {theme}", pg.evaluate("document.documentElement.getAttribute('data-theme')"), theme)
    # the arrow is only on a role's own server row (role_attribute); it opens one panel under that row, and closes again
    expect("arrows only on role_attribute rows", pg.evaluate("[...document.querySelectorAll('button.rolelink')].every(b => b.closest('tr').children[2].textContent === 'role_attribute')"), True)
    links = pg.locator("button.rolelink")
    if links.count() > 0:
        first = links.first
        name = first.get_attribute("data-open")
        expect("panels closed at start", pg.locator("tr.mrow").count(), 0)
        first.click()
        expect("a click on the arrow opens one panel", pg.locator("tr.mrow").count(), 1)
        expect("the button says it is open", first.get_attribute("aria-expanded"), "true")
        if name not in pg.locator("tr.mrow .mtitle").first.inner_text():
            fails.append(f"panel does not belong to {name}")
        if pg.locator("tr.mrow table.members tbody tr").count() == 0:
            fails.append("the panel lists nothing")
        expect("the panel opens under the row it belongs to", pg.evaluate("document.querySelector('tr.mrow').previousElementSibling.contains(document.querySelector('button.rolelink[aria-expanded=true]'))"), True)
        first.click()
        expect("a second click closes the panel", pg.locator("tr.mrow").count(), 0)
        if links.count() > 1:
            links.nth(0).click(); links.nth(1).click()
            expect("opening another role closes the first", pg.locator("tr.mrow").count(), 1)
        pg.select_option("#f-level", "server")
        expect("a filter change closes an open panel", pg.locator("tr.mrow").count(), 0)
        # a role name on another level jumps to the role's row, clears the filter that hides it and opens the panel
        pg.select_option("#f-level", "database")
        jumps = pg.locator("#inv-body button.rolejump")
        if jumps.count() > 0:
            target = jumps.first.get_attribute("data-jump")
            jumps.first.click()
            expect("a role link clears the filter that hides the role's row", pg.locator("#f-level").input_value(), "")
            expect("a role link opens the panel of that role", pg.evaluate("(document.querySelector('button.rolelink[aria-expanded=true]') || {}).dataset?.open"), target)
            expect("one panel after a jump", pg.locator("tr.mrow").count(), 1)
        pg.select_option("#f-level", "")
        expect("the filters still work after a panel was opened", rows(), total)
    expect("script elements in the page (only ours)", pg.evaluate("document.querySelectorAll('script').length"), 1)
    expect("JavaScript errors", errors, [])
    b.close()
if fails:
    print("\n".join(fails)); sys.exit(1)
print("html_check: ok")
