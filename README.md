# Firebird

A web browser for [Phoenix OS](https://github.com/MADDXSTUDIOS/Phoenix-OS), by Phoenix Software.

Firebird shows real websites on a CC: Tweaked computer: text, links, colours, boxes and
header bars from the page's own styles. Websites hosted inside Minecraft are planned.

**Status:** test builds on the `dev` branch. It'll be on the Ember Store when it's ready.

## Try it

In the Phoenix OS Shell:

    wget run https://raw.githubusercontent.com/MADDXSTUDIOS/Firebird-Browser/dev/install.lua

Then open **Firebird** from the Start menu.

## Files

- `main.lua`: the browser (toolbar, history, loading, the page on screen)
- `fbhtml.lua`: the page engine (HTML, a little CSS, layout). Shared with Firebird Host and Builder later.
- `tests/`: end-to-end tests in Phoenix's emulator

© Phoenix Software
