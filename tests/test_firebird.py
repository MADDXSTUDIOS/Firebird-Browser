#!/usr/bin/env python3
"""End-to-end test of Firebird inside Phoenix OS, in Phoenix's emulator.

    CC_LUA=/path/to/CC-Tweaked/.../data/computercraft/lua PHOENIX=/path/to/phoenix-os \\
        python3 tests/test_firebird.py [shots_dir]

Websites are served from tests/pages: https://test.firebird/<file> and a couple of
real pages saved from the web (see URLS below).
"""
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
PHOENIX = os.environ.get("PHOENIX", os.path.join(os.path.dirname(REPO), "phoenix-os"))
sys.path.insert(0, os.path.join(PHOENIX, "tools", "emu"))
import test_phoenix as tp  # noqa: E402  (Phoenix's own test helpers)
from emu import Emu  # noqa: E402

PAGES = os.path.join(HERE, "pages")
URLS = {
    "https://pypi.org/project/requests/": "pypi-requests.html",
    "https://github.com/MADDXSTUDIOS/phoenix-os": "github-phoenix.html",
}
fetched = []


def http_map(url):
    fetched.append(url)
    if url == "http://frogfind.com/":
        return os.path.join(PAGES, "form.html")
    if url in URLS:
        return os.path.join(PAGES, URLS[url])
    pre = "https://test.firebird/"
    if url.startswith(pre):
        p = os.path.join(PAGES, url[len(pre):].split("#")[0].split("?")[0] or "test.html")
        return p if os.path.isfile(p) else None
    return None


check, text, shot = tp.check, tp.text, tp.shot


def address(e, url):
    """Tap the address bar, type, press Enter."""
    e.click(20, 2)
    e.type(url)
    e.key("enter", settle=0.5)
    e.run(3)


def main():
    tmp = tempfile.mkdtemp(prefix="firebird-emu-")
    root = os.path.join(tmp, "computer")
    tp.install(root)
    app = os.path.join(root, "opt", "firebird")
    os.makedirs(app)
    for f in ("main.lua", "fbhtml.lua", "app.cfg"):
        shutil.copy2(os.path.join(REPO, f), app)
    tp.GROUPED["Firebird"] = "Programs"

    e = Emu(tp.LUA, root, http_map=http_map, http_delay=0.3, printers={"top": {"paper": 64, "ink": 64, "out": 13}})
    e.boot()
    e.run(2)
    e.type("aaron"); e.key("enter"); e.type("pw"); e.key("enter"); e.type("pw"); e.key("enter", settle=1)
    e.run(3)
    check(tp.desktop(e), "Phoenix desktop")

    tp.menu(e, "Firebird")
    e.run(2)
    t = text(e)
    check("FrogFind!" in t and any(u == "http://frogfind.com/" for u in fetched), "Firebird opens on FrogFind")
    shot(e, "01_home")

    address(e, "test.firebird/test.html")
    t = text(e)
    check("Welcome to Guest City" in t, "a typed address opens the page")
    check("Hidden menu" not in t and "alert" not in t and "font-family" not in t,
          "hidden parts, scripts and styles aren't shown")
    check("caf\xe9" in t or "caf#" in t, "accented letters come through")
    check("Firebird test page - Firebird" in t, "the window is named after the page")
    shot(e, "02_page")

    # scroll down by dragging (touch)
    e.drag(20, 14, 20, 4)
    e.run(0.5)
    check("Welcome to Guest City" not in text(e), "dragging the page scrolls it")
    shot(e, "03_scrolled")
    e.drag(20, 4, 20, 18)
    e.drag(20, 4, 20, 18)

    # follow a link
    pos = e.find("link to another page")
    check(pos, "the link is on screen")
    e.click(pos[0] + 2, pos[1], settle=0.3)
    e.run(3)
    check("You followed the link" in text(e), "tapping a link opens it")
    check("test.firebird/second.html" in text(e), "the address bar shows where we are")
    shot(e, "04_followed")

    # back
    e.click(2, 2, settle=0.3)
    e.run(3)
    check("Welcome to Guest City" in text(e), "Back goes back")

    # an anchor on the same page
    pos = e.find("anchor link")
    e.click(pos[0] + 2, pos[1], settle=0.3)
    e.run(1)
    check("House rules" in text(e) and "Welcome to Guest City" not in text(e), "an anchor link jumps down the page")
    shot(e, "05_anchor")

    # a site that isn't there
    address(e, "nowhere.example")
    check("Can't open this page" in text(e), "a site that can't be reached gets a proper message")
    shot(e, "06_error")

    # a real page saved from the web
    address(e, "https://pypi.org/project/requests/")
    e.run(10)
    t = text(e)
    check("requests" in t and "Can't open" not in t, "a real web page (PyPI) loads")
    shot(e, "07_pypi")
    for _ in range(6):
        e.drag(20, 16, 20, 3)
    e.run(0.5)
    shot(e, "08_pypi_scrolled")

    address(e, "https://github.com/MADDXSTUDIOS/phoenix-os")
    e.run(10)
    check("Phoenix-OS" in text(e) or "Sign in" in text(e), "a big real page (GitHub) loads")
    shot(e, "08b_github")

    # searching
    address(e, "minecraft redstone")
    check(any(u.startswith("https://lite.duckduckgo.com/lite/?q=minecraft") for u in fetched),
          "typing words searches DuckDuckGo")

    # forms: a FrogFind-style search box
    address(e, "test.firebird/form.html")
    check("FrogFind!" in text(e) and "Ribbbit!" in text(e), "a page with a search form")
    pos = e.find("Find:")
    e.click(pos[0] + 7, pos[1], settle=0.3)
    e.type("redstone lamp")
    e.run(0.3)
    check("redstone lamp" in text(e), "tapping the search box lets you type in it")
    shot(e, "10_form_typing")
    e.key("enter", settle=0.5)
    e.run(3)
    check(any("results.html?q=redstone+lamp" in u for u in fetched), "Enter sends the search (as ?q=redstone+lamp)")
    check("Search results" in text(e), "and the results page opens")
    shot(e, "11_form_results")
    e.click(2, 2, settle=0.3)
    e.run(3)
    pos = e.find("Find:")
    e.click(pos[0] + 7, pos[1], settle=0.3)
    e.type("diamonds")
    pos = e.find("Ribbbit!")
    e.click(pos[0] + 2, pos[1], settle=0.3)
    e.run(3)
    check(any("results.html?q=diamonds" in u for u in fetched), "the page's own button sends it too")
    e.click(2, 2, settle=0.3)
    e.run(3)
    check("Orange" in text(e), "a drop-down shows its first choice")
    pos = e.find("Orange")
    e.click(pos[0] + 1, pos[1], settle=0.3)
    check("Blue" in text(e), "tapping a drop-down moves to the next choice")
    pos = e.find("[ ]")
    e.click(pos[0] + 1, pos[1], settle=0.3)
    check("[x]" in text(e), "tapping a tick box ticks it")
    shot(e, "12_form_fields")
    pos = e.find("Submit form")
    e.click(pos[0] + 2, pos[1], settle=0.3)
    e.run(3)
    check("Form sent" in text(e) and any(u.endswith("/posted.html") for u in fetched), "a posted form is sent")

    # bookmarks, history and suggestions
    address(e, "test.firebird/test.html")
    e.click(e.w - 1, 2, settle=0.3)
    pos = e.find("Bookmark this page")
    check(pos, "the menu offers Bookmark this page")
    e.click(pos[0] + 2, pos[1], settle=0.3)
    e.click(e.w - 1, 2, settle=0.3)
    check("Remove bookmark" in text(e), "and then offers to remove it")
    pos = e.find("Bookmarks")
    e.click(pos[0] + 2, pos[1], settle=0.3)
    e.run(2)
    check("Firebird test page" in text(e) and "[remove]" in text(e), "Bookmarks lists it")
    shot(e, "13_bookmarks")
    e.click(e.w - 1, 2, settle=0.3)
    pos = e.find("History")
    e.click(pos[0] + 2, pos[1], settle=0.3)
    e.run(2)
    t = text(e)
    check("Today" in t and "Results" in t and "Firebird test page" in t, "History lists today's pages, newest first")
    shot(e, "14_history")
    hist = os.path.join(root, "usr", "aaron", ".firebird", "history")
    check(os.path.isfile(hist) and "test.firebird" in open(hist, encoding="latin-1").read(), "history is saved in your home folder")
    e.click(20, 2, settle=0.3)
    e.type("test.fire")
    e.run(0.3)
    rows = e.screen()
    check(any("Firebird test page" in r for r in rows[2:7]), "typing in the address bar suggests pages you've been to")
    shot(e, "15_suggest")
    y = next(i for i, r in enumerate(rows[2:7], 2) if "Firebird test page" in r)
    e.click(15, y + 1, settle=0.3)
    e.run(3)
    check("Welcome to Guest City" in text(e), "tapping a suggestion goes there")

    # the home page again from the menu
    e.click(e.w - 1, 2, settle=0.3)
    shot(e, "09_menu")
    pos = e.find("Home")
    e.click(pos[0] + 1, pos[1], settle=0.3)
    e.run(2)
    check("FrogFind!" in text(e), "Menu > Home goes to FrogFind")

    # Menu > Print page: the page laid out again at a printed page's width
    e.click(e.w - 1, 2, settle=0.3)
    rows = e.screen()
    y = next(i for i, r in enumerate(rows) if "Print page" in r)
    e.click(rows[y].find("Print page") + 2, y + 1, settle=0.5)
    check("Print:" in text(e) and "Printer (top)" in text(e), "Menu > Print page opens the Print box")
    shot(e, "09b_print")
    e.key("enter", settle=0.3)
    e.run(3)
    pages = e.printed("top")
    check(len(pages) >= 1 and "FrogFind" in pages[0][1] and all(len(l) <= 25 for _t, x in pages for l in x.split("\n")),
          "and the page comes out of the printer, fitted to the paper")
    p = e.find(" OK ")
    if p:
        e.click(p[0] + 1, p[1], settle=0.2)

    # tabs: the tab button (the count, by the menu) has New tab
    rows = e.screen()
    check(rows[1][e.w - 5:e.w - 2].strip() == "1", "the toolbar shows how many tabs are open")
    e.click(e.w - 4, 2, settle=0.3)
    pos = e.find("New tab")
    check(pos and "Close this tab" in text(e), "tapping it offers New tab and Close")
    shot(e, "15b_tab_menu")
    e.click(pos[0] + 2, pos[1], settle=0.3)
    e.run(3)
    rows = e.screen()
    check("+" in rows[2] and rows[2].count("FrogFind") >= 1, "New tab adds a tab strip")
    address(e, "test.firebird/test.html")
    rows = e.screen()
    check("Firebird test" in rows[2] and "FrogFind" in rows[2], "each tab has its own page")
    shot(e, "16_tabs")
    x = rows[2].find("FrogFind")
    e.click(x + 2, 3, settle=0.3)
    e.run(1)
    check("FrogFind!" in text(e) and "Welcome to Guest City" not in text(e), "tapping a tab switches to it")
    rows = e.screen()
    x = rows[2].find("Firebird test")
    e.click(x + 2, 3, settle=0.3)
    e.run(1)
    check("Welcome to Guest City" in text(e), "and back again, where it was")
    rows = e.screen()
    xc = rows[2].find("#", rows[2].find("Firebird test"))  # the active tab's close button
    e.click(xc + 1, 3, settle=0.3)
    e.run(1)
    rows = e.screen()
    check("+" not in rows[2] and "FrogFind" in text(e), "closing a tab leaves the other (and the strip goes with one tab)")

    print("all %d checks passed" % tp.passed)
    shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
