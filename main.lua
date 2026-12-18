-- Firebird: a web browser for Phoenix OS, by Phoenix Software.
-- Real websites for now (as text, links and colour); websites hosted inside
-- Minecraft come later. The page engine is fbhtml.lua.
local ui = require("ui")
local html = require("fbhtml")

local VERSION = "0.3.2"
local UA = "Firebird/" .. VERSION .. " (Phoenix OS; CC:Tweaked)"
local HOME = "http://frogfind.com/" -- the start page (Firebird's own is firebird:home)
local HELP = "https://phoenixsoftwaremx.github.io/firebird/help.html" -- Menu > Help
local SEARCH = "https://lite.duckduckgo.com/lite/?q="

local t = term.current()
local W, H = t.getSize()
-- the address bar: Phoenix's light grey, so it stands out from the white page
local FIELD = colors.lightGray
local form = ui.form(t, { bg = colors.white })

------------------------------------------------------------------ state
local page             -- what's showing: { lines, links, anchors, title, url, toks, ... }
local top = 1          -- the first page line on screen
local hist, at = {}, 0 -- history: { url =, top = }, and where we are in it
local visited = {}
local loading          -- { url =, id =, phase =, progress = }
local work             -- the coroutine reading or laying out a page
local status = ""
local tabs, cur = { {} }, 1 -- tabs: each keeps its own page, history and place
local useStyles = true -- Menu > Page styles
local cssCache = {}    -- style sheets already downloaded, by address
-- the screen's colours, so a site's colours can be matched to the nearest
local palette = {}
for i = 0, 15 do
    local c = 2 ^ i
    local r, g, b = t.getPaletteColour(c)
    palette[c] = math.floor(r * 255 + 0.5) * 65536 + math.floor(g * 255 + 0.5) * 256 + math.floor(b * 255 + 0.5)
end
local press            -- where a finger or the mouse went down on the page
local editing          -- the form field being typed into (its number), or nil
local editPos          -- where its cursor is on screen

local addr, pageBox, backBtn, fwdBtn, reloadBtn, menuBtn
local submit, useField, historyPage, bookmarksPage, suggestBox, strip, tabBtn, tabMenu

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

------------------------------------------------------------------ history and bookmarks
-- Kept per user, in their own home folder (a guest's goes when they sign out).
local DATA = (phoenix and phoenix.user and phoenix.user()) and ("/usr/" .. phoenix.user() .. "/.firebird") or "/.firebird"
local MAX_HISTORY = 100
local function loadList(name)
    local f = fs.open(DATA .. "/" .. name, "r")
    if not f then return {} end
    local data = textutils.unserialize(f.readAll() or "")
    f.close()
    return type(data) == "table" and data or {}
end
local function saveList(name, list)
    if not fs.isDir(DATA) then fs.makeDir(DATA) end
    local f = fs.open(DATA .. "/" .. name, "w")
    if f then f.write(textutils.serialize(list)) f.close() end
end
local history = loadList("history")
local bookmarks = loadList("bookmarks")

local function remember(url, title)
    if url:match("^firebird:") then return end
    for i = #history, 1, -1 do if history[i].url == url then table.remove(history, i) end end
    table.insert(history, 1, { url = url, title = title, time = os.epoch("utc") })
    while #history > MAX_HISTORY do table.remove(history) end
    saveList("history", history)
end
local function bookmarked(url)
    for i, b in ipairs(bookmarks) do if b.url == url then return i end end
end

local function host(url)
    return url:match("^%a[%w+.-]*://([^/?#]+)") or url
end

local function urlDecode(s)
    return (s:gsub("+", " "):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- What was typed in the address bar, as an address to go to.
local function toUrl(s)
    s = trim(s)
    if s == "" then return nil end
    if s:match("^firebird:") or s:match("^%a[%w+.-]*://") then return s end
    if not s:find("%s") and (s:match("^[%w%-]+%.[%w%-%.]+[%a%d]") or s:match("^localhost")) then
        return "https://" .. s
    end
    return SEARCH .. textutils.urlEncode(s)
end

-- DuckDuckGo's result links go via DuckDuckGo first: skip that.
local function unwrap(url)
    local u = url:match("^https?://duckduckgo%.com/l/%?.*uddg=([^&]+)")
    return u and urlDecode(u) or url
end

local function stripH() return #tabs > 1 and 1 or 0 end
local function pageHeight() return math.max(1, H - 2 - stripH()) end
local function maxTop() return math.max(1, (page and #page.lines or 0) - pageHeight() + 1) end
local function scrollTo(n) top = math.max(1, math.min(maxTop(), n)) end

------------------------------------------------------------------ built-in pages
local PAGES = {}
PAGES.home = [[
<title>Firebird</title>
<h1>Firebird</h1>
<p>Type a web address or something to search for in the bar at the top.</p>
<h3>Try these</h3>
<ul>
<li><a href="https://text.npr.org/">NPR News</a> (text-only news)
<li><a href="https://lite.cnn.com/">CNN Lite</a>
<li><a href="https://en.m.wikipedia.org/wiki/Minecraft">Minecraft on Wikipedia</a>
<li><a href="https://tweaked.cc/">CC: Tweaked documentation</a>
<li><a href="https://lite.duckduckgo.com/lite/">DuckDuckGo</a>
</ul>
<hr>
<p>Firebird ]] .. VERSION .. [[ by Phoenix Software. Pictures and JavaScript aren't supported,
so some sites won't work. Websites made inside Minecraft are coming.</p>
]]

local function esc(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function day(ms)
    return os.date("%Y-%m-%d", math.floor(ms / 1000))
end
historyPage = function()
    local out = { "<title>History</title><h1>History</h1>" }
    if #history == 0 then
        out[#out + 1] = "<p>Nothing yet. Pages you visit show up here.</p>"
    else
        local now = os.epoch("utc")
        local today, yesterday = day(now), day(now - 86400000)
        local group
        for _, h in ipairs(history) do
            local d = day(h.time or 0)
            local g = d == today and "Today" or d == yesterday and "Yesterday" or "Earlier"
            if g ~= group then
                if group then out[#out + 1] = "</ul>" end
                out[#out + 1] = "<h3>" .. g .. "</h3><ul>"
                group = g
            end
            out[#out + 1] = ('<li><a href="%s">%s</a>'):format(esc(h.url), esc(h.title and h.title ~= "" and h.title or h.url))
        end
        out[#out + 1] = '</ul><hr><p><a href="firebird:clear-history">Clear history</a></p>'
    end
    return table.concat(out, "\n")
end
bookmarksPage = function()
    local out = { "<title>Bookmarks</title><h1>Bookmarks</h1>" }
    if #bookmarks == 0 then
        out[#out + 1] = "<p>No bookmarks yet. On a page you like, open the menu and choose Bookmark this page.</p>"
    else
        out[#out + 1] = "<ul>"
        for i, b in ipairs(bookmarks) do
            out[#out + 1] = ('<li><a href="%s">%s</a> &nbsp; <a href="firebird:unbookmark?%d">[remove]</a>')
                :format(esc(b.url), esc(b.title and b.title ~= "" and b.title or b.url), i)
        end
        out[#out + 1] = "</ul>"
    end
    return table.concat(out, "\n")
end

local function errorPage(url, why, hint)
    return ("<title>Can't open this page</title><h1>Can't open this page</h1><p>%s</p><p>%s</p>"
        .. "<p><a href=\"%s\">Try again</a> &middot; <a href=\"%s\">Home</a></p>")
        :format(esc(why), esc(hint or ""), esc(url), HOME)
end

-- CC's reasons, said in plain words.
local function explain(err)
    err = tostring(err or "")
    if err:find("not permitted") or err:find("[Bb]locked") then
        return "This server doesn't let computers visit " .. "that site.",
            "Whoever runs the server decides which sites computers can reach."
    elseif err:find("[Uu]nknown host") or err:find("resolve") then
        return "There's no website at that address.", "Check it's typed right."
    elseif err:find("[Tt]imed? ?out") then
        return "The site took too long to answer.", "It might be down. Try again in a bit."
    elseif err:find("[Ii]nvalid URL") or err:find("[Mm]alformed") then
        return "That isn't a web address Firebird understands.", "Web addresses start with http:// or https://."
    end
    return "Something went wrong: " .. err, nil
end

------------------------------------------------------------------ loading
-- a little space between the toolbar and the page
local function pad(p)
    table.insert(p.lines, 1, {})
    for k, v in pairs(p.anchors) do p.anchors[k] = v + 1 end
    return p
end

local function finish(p, url, keepTop)
    local post = loading and loading.post
    page = pad(p)
    page.post = post
    editing, editPos = nil, nil
    page.url = url
    visited[url] = true
    page.error = page.title == "Can't open this page"
    if not url:match("^firebird:") and not page.error then remember(url, page.title) end
    if hist[at] then hist[at].url = url end
    local frag = url:match("#(.+)$")
    if keepTop then scrollTo(keepTop)
    elseif frag and page.anchors[frag] then scrollTo(page.anchors[frag])
    else top = 1 end
    if not url:match("^firebird:") then addr:set(url) else addr:set("") end
    local tt = page.title or ""
    phoenix.window.setTitle((tt ~= "" and tt ~= "Firebird") and (tt .. " - Firebird") or "Firebird")
    tabs[cur].title = tt ~= "" and tt or host(url)
    status = url:match("^firebird:") and "" or host(url)
    loading, work = nil, nil
    form:setFocus(pageBox)
    if page.refresh and page.refresh.delay <= 3 then
        page.refreshTimer = os.startTimer(math.max(0.1, page.refresh.delay))
    end
end

-- Read and lay out a page a bit at a time (big pages take a while on a CC computer).
local function build(src, url, o)
    o = o or {}
    local keepTop = o.top
    work = coroutine.create(function()
        local toks = o.toks or html.parse(src, {
            utf8 = o.utf8,
            tick = function(f) loading.progress = f * 0.6 coroutine.yield() end,
        })
        -- the page's style sheets: in the page, and linked (downloaded once, then kept)
        local sheets = o.sheets
        if not sheets and useStyles and not o.plain then
            sheets = {}
            local srcs = html.styleSources(toks, url)
            local text = {}
            for i, href in ipairs(srcs.links) do
                if i > 4 then break end
                if cssCache[href] == nil then
                    loading.phase = "styles"
                    cssCache[href] = coroutine.yield("fetch", href) or false
                    loading.phase = "read"
                end
                if cssCache[href] then text[#text + 1] = cssCache[href] end
            end
            for _, css in ipairs(srcs.inline) do text[#text + 1] = css end
            local sheet
            for _, css in ipairs(text) do
                if #css < 400000 then sheet = html.css(css, sheet) coroutine.yield() end
            end
            if sheet then sheets[1] = sheet end
        end
        local p = html.layout(toks, W - 2, {
            base = url, sheets = sheets, palette = palette,
            tick = function(f) loading.progress = 0.6 + f * 0.4 coroutine.yield() end,
        })
        p.toks, p.sheets = toks, sheets
        return p
    end)
    loading = loading or { url = url }
    loading.phase = "read"
    loading.progress = 0
    loading.top = keepTop
    os.queueEvent("firebird_work")
end

local function stepWork(...)
    if not work then return end
    local ok, res, arg = coroutine.resume(work, ...)
    if not ok then
        local url = loading.url
        work = nil
        build(errorPage(url, "Firebird couldn't read this page.", tostring(res)), "firebird:error")
        return
    end
    if coroutine.status(work) == "dead" then
        finish(res, loading.url, loading.top)
    elseif res == "fetch" then
        -- it wants a style sheet: download it, and carry on when it arrives
        loading.wait = arg
        local ok2 = http and http.request({ url = arg, binary = true, headers = { ["User-Agent"] = UA } })
        if not ok2 then loading.wait = nil stepWork(nil) end
    else
        os.queueEvent("firebird_work")
    end
end

local function charsetOf(headers, body)
    local ct
    for k, v in pairs(headers or {}) do if k:lower() == "content-type" then ct = v end end
    local cs = ct and ct:match("[Cc]harset=[\"']?([%w%-_]+)")
    if not cs then cs = body:sub(1, 2048):match("<meta[^>]-charset=[\"']?([%w%-_]+)") end
    return ct and ct:lower() or "", cs and cs:lower() or "utf-8"
end

local function gotBody(url, body, headers, code)
    local ct, cs = charsetOf(headers, body)
    local isHtml = ct == "" or ct:find("html") or ct:find("xml")
    if not isHtml and not ct:find("^text/") and not ct:find("json") and not ct:find("javascript") then
        local kind = ct:match("^(%w+)/") or "file"
        local what = kind == "image" and "a picture" or kind == "video" and "a video" or kind == "audio" and "a sound" or "a file"
        build(("<title>%s</title><h1>%s</h1><p>This is %s (%s). Firebird can't show these yet.</p><p><a href=\"%s\">Back home</a></p>")
            :format(esc(host(url)), esc(url:match("([^/]+)/?$") or url), what, esc(ct), HOME), url)
        return
    end
    local utf8 = not (cs:find("8859") or cs:find("1252") or cs == "latin1" or cs == "ascii" or cs == "us-ascii")
    if not isHtml then
        -- plain text: show it exactly as it is
        build(nil, url, { utf8 = utf8, toks = {
            { "open", "pre", {}, false }, { "text", html.entities(utf8 and html.fromUtf8(body) or body) }, { "close", "pre" },
        } })
        return
    end
    build(body, url, { utf8 = utf8 })
end

-- Go to an address. o.history: coming from Back/Forward (don't add to the list).
local function go(url, o)
    o = o or {}
    url = unwrap(url)
    -- just a site name: its front page ("https://example.com" is "https://example.com/")
    if url:match("^https?://[^/?#]+$") then url = url .. "/" end
    -- the same page, another part of it
    if page and not o.reload and page.url and url:match("^[^#]*") == page.url:match("^[^#]*") and url:find("#") then
        local frag = url:match("#(.+)$")
        if not o.history then
            if hist[at] then hist[at].top = top end
            for i = #hist, at + 1, -1 do hist[i] = nil end
            at = at + 1
            hist[at] = { url = url }
        end
        page.url = url
        if page.anchors[frag] then scrollTo(page.anchors[frag]) end
        addr:set(url)
        return
    end
    if not o.history then
        if hist[at] then hist[at].top = top end
        for i = #hist, at + 1, -1 do hist[i] = nil end
        at = at + 1
        hist[at] = { url = url, post = o.post }
    end
    work = nil
    if page and page.refreshTimer then os.cancelTimer(page.refreshTimer) end
    addr:set(url:match("^firebird:") and "" or url)
    local name = url:match("^firebird:([%w%-]+)")
    if name == "clear-history" then
        history = {}
        saveList("history", history)
        url, name = "firebird:history", "history"
    elseif name == "unbookmark" then
        local i = tonumber(url:match("%?(%d+)") or "")
        if i and bookmarks[i] then table.remove(bookmarks, i) saveList("bookmarks", bookmarks) end
        url, name = "firebird:bookmarks", "bookmarks"
    end
    if name == "history" or name == "bookmarks" then
        loading = { url = url, top = o.top }
        build(name == "history" and historyPage() or bookmarksPage(), url, { top = o.top })
        return
    end
    if name then
        loading = { url = url, top = o.top }
        build(PAGES[name] or errorPage(url, "There's no Firebird page called " .. name .. "."), url, { top = o.top })
        return
    end
    local scheme = url:match("^(%a[%w+.-]*):") or ""
    scheme = scheme:lower()
    if scheme ~= "http" and scheme ~= "https" then
        loading = { url = url }
        build(errorPage(url, "Firebird can't open " .. scheme .. ": links.",
            scheme == "mailto" and "That's an email address. There's no email here yet." or nil), url)
        return
    end
    if not http then
        loading = { url = url }
        build(errorPage(url, "The internet is turned off on this server.",
            "CC: Tweaked's http setting has to be on for Firebird to visit websites."), url)
        return
    end
    loading = { url = url, phase = "download", progress = 0, top = o.top, post = o.post }
    status = "Connecting to " .. host(url) .. "..."
    local headers = {
        ["User-Agent"] = UA,
        ["Accept"] = "text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.5",
    }
    if o.post then headers["Content-Type"] = "application/x-www-form-urlencoded" end
    local ok, err = http.request({ url = url, binary = true, headers = headers,
        method = o.post and "POST" or nil, body = o.post })
    if ok == false then
        local why, hint = explain(err)
        build(errorPage(url, why, hint), url)
    end
end

-- Send a form: its fields as name=value pairs, by address (get) or posted.
submit = function(from)
    if not page then return end
    local fi = from.form
    local f = fi and page.forms[fi]
    if not f then return end
    local parts = {}
    local function add(name, value)
        parts[#parts + 1] = textutils.urlEncode(name) .. "=" .. textutils.urlEncode(value or "")
    end
    for _, fld in ipairs(page.inputs) do
        if fld.form == fi and fld.name and fld.name ~= "" then
            local t = fld.type
            if t == "submit" or t == "button" or t == "reset" then
                if fld == from and t == "submit" then add(fld.name, fld.value) end
            elseif t == "checkbox" or t == "radio" then
                if fld.checked then add(fld.name, fld.value ~= "" and fld.value or "on") end
            elseif t == "select" then
                local o = fld.options[fld.pick or 1]
                if o then add(fld.name, o.value or (o.text:gsub("^%s+", ""):gsub("%s+$", ""))) end
            else
                add(fld.name, fld.value)
            end
        end
    end
    local qs = table.concat(parts, "&")
    editing, editPos = nil, nil
    if f.method == "post" then
        go(f.action, { post = qs })
    else
        go(f.action:gsub("[?#].*$", "") .. "?" .. qs)
    end
end

-- A tap on a form field.
useField = function(i)
    local f = page.inputs[i]
    if not f then return end
    local t = f.type
    if t == "checkbox" then f.checked = not f.checked
    elseif t == "radio" then
        for _, o in ipairs(page.inputs) do
            if o.type == "radio" and o.form == f.form and o.name == f.name then o.checked = false end
        end
        f.checked = true
    elseif t == "select" then
        f.pick = ((f.pick or 1) % math.max(1, #f.options)) + 1
    elseif t == "submit" then submit(f)
    elseif t == "button" or t == "reset" then
    else
        editing = i
        form:setFocus(pageBox)
    end
end

local function back()
    if at > 1 then
        if hist[at] then hist[at].top = top end
        at = at - 1
        go(hist[at].url, { history = true, top = hist[at].top, post = hist[at].post })
    end
end
local function forward()
    if at < #hist then
        if hist[at] then hist[at].top = top end
        at = at + 1
        go(hist[at].url, { history = true, top = hist[at].top, post = hist[at].post })
    end
end
local function reload()
    if loading then
        -- it's the Stop button while loading
        work, loading = nil, nil
        status = "Stopped"
        if page then addr:set(page.url and not page.url:match("^firebird:") and page.url or "") end
        return
    end
    if page and page.url then go(page.url, { history = true, reload = true, top = top, post = page.post }) end
end

------------------------------------------------------------------ the page on screen
-- A form field's box, as it is now (fields are filled in here, not in the page engine).
local function fieldText(f, width, isEditing)
    local t = f.type
    if t == "checkbox" then return f.checked and "[x]" or "[ ]" end
    if t == "radio" then return f.checked and "(o)" or "( )" end
    if t == "select" then
        local o = f.options and f.options[f.pick or 1]
        local label = o and (o.text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) or ""
        return (" " .. label):sub(1, width - 2) .. (" "):rep(math.max(0, width - 2 - #label - 1)) .. "\31 "
    end
    if t == "submit" or t == "button" or t == "reset" then return nil end -- drawn as it came
    local v = f.value or ""
    if t == "password" then v = ("*"):rep(#v) end
    if v == "" and not isEditing and f.placeholder then
        return (" " .. f.placeholder):sub(1, width) .. (" "):rep(math.max(0, width - #f.placeholder - 1)), true
    end
    local room = width - 2
    if #v > room then v = v:sub(-room) end
    return " " .. v .. (" "):rep(width - 1 - #v)
end

local function linkAt(x, y)
    if not page then return end
    local line = page.lines[top + y - pageBox.y]
    if not line then return end
    local cx = pageBox.x + 1
    for _, s in ipairs(line) do
        if x >= cx and x < cx + #s[1] then return s[4] end
        cx = cx + #s[1]
    end
end

pageBox = {
    x = 1, y = 2, w = W, h = pageHeight(), focusable = true,
    hit = function(self, x, y) return x >= self.x and x < self.x + self.w and y >= self.y and y < self.y + self.h end,
    draw = function(self, tt)
        local lines = page and page.lines or {}
        local textW = self.w - 1
        local pbg = page and page.bg or colors.white
        for r = 1, self.h do
            local line = lines[top + r - 1]
            tt.setCursorPos(self.x, self.y + r - 1)
            tt.setBackgroundColour(pbg)
            tt.write((" "):rep(textW))
            if line and line.fill then
                -- a box's background, from its left edge across
                local fx = line.fx or 0
                tt.setCursorPos(self.x + (fx == 0 and 0 or fx + 1), self.y + r - 1)
                tt.setBackgroundColour(line.fill)
                tt.write((" "):rep(textW - (fx == 0 and 0 or fx + 1)))
            end
            tt.setCursorPos(self.x + 1, self.y + r - 1)
            if line then
                local used = 0
                for _, s in ipairs(line) do
                    local seg = s[1]
                    local fg = s[2]
                    local f = s[4] and s[4] < 0 and page.inputs[-s[4]]
                    if f then
                        local shown, hint = fieldText(f, #seg, editing == -s[4])
                        if shown then seg = shown end
                        if hint then fg = colors.gray end
                        if editing == -s[4] then
                            local v = f.value or ""
                            editPos = { self.x + 1 + used + math.min(#v, #seg - 2) + 1, self.y + r - 1 }
                        end
                    end
                    local txt = seg:sub(1, textW - 1 - used)
                    if #txt == 0 then break end
                    if s[4] and visited[page.links[s[4]]] and fg == colors.blue and s[3] ~= colors.purple then fg = colors.purple end
                    tt.setTextColour(fg)
                    tt.setBackgroundColour(s[3])
                    tt.write(txt)
                    used = used + #txt
                end
            end
        end
        -- scroll bar
        local total = #lines
        for r = 1, self.h do
            tt.setCursorPos(self.x + self.w - 1, self.y + r - 1)
            tt.setBackgroundColour(colors.lightGray)
            tt.write(" ")
        end
        if total > self.h then
            local size = math.max(1, math.floor(self.h * self.h / total))
            local pos = math.floor((top - 1) / math.max(1, total - self.h) * (self.h - size) + 0.5)
            tt.setBackgroundColour(colors.gray)
            for r = 1, size do
                tt.setCursorPos(self.x + self.w - 1, self.y + pos + r - 1)
                tt.write(" ")
            end
        end
    end,
    click = function(self, btn, x, y)
        if x == self.x + self.w - 1 and page then
            -- the scroll bar: jump there
            scrollTo(math.floor((y - self.y) / math.max(1, self.h - 1) * (maxTop() - 1)) + 1)
            press = { bar = true }
            return
        end
        press = { x = x, y = y, top = top, btn = btn }
    end,
    scroll = function(_, dir) scrollTo(top + dir * 3) end,
    cursor = function()
        if editing and editPos then return editPos[1], editPos[2] end
    end,
    char = function(_, ch)
        local f = editing and page and page.inputs[editing]
        if f then f.value = (f.value or "") .. ch end
    end,
    key = function(_, k)
        local f = editing and page and page.inputs[editing]
        if f then
            if k == keys.backspace then f.value = (f.value or ""):sub(1, -2) return true end
            if k == keys.enter then
                if f.type == "textarea" then f.value = (f.value or "") .. "\n" else submit(f) end
                return true
            end
            if k == keys.tab then editing = nil return true end
            return true
        end
        local ph = pageHeight()
        if k == keys.up then scrollTo(top - 1)
        elseif k == keys.down then scrollTo(top + 1)
        elseif k == keys.pageUp then scrollTo(top - ph + 1)
        elseif k == keys.pageDown or k == keys.space then scrollTo(top + ph - 1)
        elseif k == keys.home then scrollTo(1)
        elseif k == keys["end"] then scrollTo(maxTop())
        elseif k == keys.backspace then back()
        else return false end
        return true
    end,
}

------------------------------------------------------------------ tabs
-- Only the tab on screen loads: one left loading picks up again when you go back to it.
local layout
local function saveTab()
    local tb = tabs[cur]
    tb.page, tb.top, tb.hist, tb.at, tb.status = page, top, hist, at, status
    tb.addr = addr and addr.value
    tb.resume = loading and loading.phase == "download" and { url = loading.url, post = loading.post } or nil
end
local function showTab(i)
    cur = i
    local tb = tabs[i]
    page, top, hist, at, status = tb.page, tb.top or 1, tb.hist or {}, tb.at or 0, tb.status or ""
    tabs[i].hist = hist
    loading, work, press, editing, editPos = nil, nil, nil, nil, nil
    if addr then addr:set(tb.addr or "") end
    local tt = page and page.title or ""
    phoenix.window.setTitle((tt ~= "" and tt ~= "Firebird") and (tt .. " - Firebird") or "Firebird")
    form:setFocus(pageBox)
    if tb.resume then
        local r = tb.resume
        tb.resume = nil
        go(r.url, { history = true, post = r.post })
    end
end
local function newTab(url)
    saveTab()
    tabs[#tabs + 1] = { hist = {}, at = 0, title = "New tab" }
    layout()
    showTab(#tabs)
    hist, at = tabs[cur].hist, 0
    page = nil
    go(url or HOME)
end
local function closeTab(i)
    if #tabs == 1 then
        -- the last tab: start it again
        tabs[1] = { hist = {}, at = 0 }
        showTab(1)
        page = nil
        go(HOME)
        return
    end
    if i == cur then
        table.remove(tabs, i)
        layout()
        showTab(math.min(i, #tabs))
    else
        saveTab()
        table.remove(tabs, i)
        if i < cur then cur = cur - 1 end
        layout()
    end
end

tabMenu = function()
    saveTab()
    local items = {}
    for i, tb in ipairs(tabs) do
        local label = (i == cur and page and page.title) or tb.title or "New tab"
        items[#items + 1] = { (i == cur and "\7 " or "  ") .. ui.fit(label, 22), function()
            if i ~= cur then showTab(i) end
        end }
    end
    items[#items + 1] = { "-" }
    items[#items + 1] = { "+ New tab", function() newTab() end }
    items[#items + 1] = { "\215 Close this tab", function() closeTab(cur) end }
    ui.contextMenu(t, W - 27, 2, items)
end

strip = { x = 1, y = 2, h = 1 }
function strip:hit(_, y) return y == 2 and #tabs > 1 end
function strip:draw(tt)
    tt.setCursorPos(1, 2)
    tt.setBackgroundColour(colors.gray)
    tt.write((" "):rep(W))
    self.spots = {}
    local room = W - 4
    local tw = math.max(6, math.min(16, math.floor(room / #tabs)))
    local x = 1
    for i, tb in ipairs(tabs) do
        if x + tw - 1 > room then break end
        local on = i == cur
        local label = (on and page and page.title) or tb.title or "New tab"
        if on and loading then label = "Loading..." end
        local text = " " .. ui.fit(label, tw - 3) .. (on and "\215" or " ")
        tt.setCursorPos(x, 2)
        tt.setBackgroundColour(on and colors.white or colors.lightGray)
        tt.setTextColour(on and colors.black or colors.gray)
        tt.write(text .. (" "):rep(tw - 1 - #text))
        self.spots[#self.spots + 1] = { x1 = x, x2 = x + tw - 2, i = i, close = on and x + #text - 1 or nil }
        x = x + tw
    end
    tt.setCursorPos(W - 2, 2)
    tt.setBackgroundColour(colors.gray)
    tt.setTextColour(colors.white)
    tt.write(" + ")
end
function strip:click(_, x)
    if x >= W - 2 then newTab() return end
    for _, sp in ipairs(self.spots or {}) do
        if x >= sp.x1 and x <= sp.x2 then
            if sp.close and x == sp.close then closeTab(sp.i)
            elseif sp.i ~= cur then saveTab() showTab(sp.i) end
            return
        end
    end
end

------------------------------------------------------------------ suggestions
-- While typing in the address bar: bookmarks and pages you've been to that match.
local function suggestions()
    if not addr or form.focus ~= addr then return {} end
    local q = trim(addr.value or ""):lower()
    if q == "" or (page and q == (page.url or ""):lower()) then return {} end
    local out, seen = {}, {}
    local function try(list, star)
        for _, h in ipairs(list) do
            if #out >= 5 then return end
            if not seen[h.url] and (h.url:lower():find(q, 1, true) or (h.title or ""):lower():find(q, 1, true)) then
                seen[h.url] = true
                out[#out + 1] = { url = h.url, title = h.title, star = star }
            end
        end
    end
    try(bookmarks, true)
    try(history, false)
    return out
end

suggestBox = { x = 11, y = 2, w = 1, h = 0 }
function suggestBox:hit(x, y)
    return self.h > 0 and x >= self.x and x < self.x + self.w and y >= self.y and y < self.y + self.h
end
function suggestBox:draw(tt)
    self.items = suggestions()
    self.h = #self.items
    self.w = W - 13
    self.x = 11
    for i, it in ipairs(self.items) do
        tt.setCursorPos(self.x, self.y + i - 1)
        tt.setBackgroundColour(colors.lightGray)
        tt.setTextColour(it.star and colors.orange or colors.gray)
        tt.write(it.star and "\4 " or "  ")
        tt.setTextColour(colors.black)
        local label = (it.title and it.title ~= "") and it.title or it.url
        tt.write(ui.fit(label, self.w - 2))
    end
end
function suggestBox:click(_, _, y)
    local it = self.items and self.items[y - self.y + 1]
    if it then form:setFocus(pageBox) go(it.url) end
end

-- Print the page (on Phoenix OS): laid out again at a printed page's width, with
-- no colours, since a printer prints in one colour.
local function printPage()
    if not (page and page.toks) then return end
    local ok, printing = pcall(require, "printing")
    if not ok or not (phoenix and phoenix.printing) then
        ui.message(t, "Print", "Printing needs Phoenix OS 0.4.5 or newer.")
        return
    end
    local laid = html.layout(page.toks, printing.WIDTH, { base = page.url, sheets = {} })
    local lines = {}
    for _, line in ipairs(laid.lines) do
        local text = ""
        for _, seg in ipairs(line) do text = text .. seg[1] end
        lines[#lines + 1] = (text:gsub("%s+$", "")):sub(1, printing.WIDTH)
    end
    while #lines > 0 and lines[1] == "" do table.remove(lines, 1) end
    local pages = {}
    for i = 1, math.max(1, #lines), printing.HEIGHT do
        local pg = {}
        for j = i, math.min(i + printing.HEIGHT - 1, #lines) do pg[#pg + 1] = lines[j] end
        pages[#pages + 1] = pg
    end
    printing.dialog(t, page.title or host(page.url), pages)
end

------------------------------------------------------------------ layout
local function menu()
    local items = {
        { "New tab", function() newTab() end },
        { "Close tab", function() closeTab(cur) end },
        { "-" },
        { "Home", function() go(HOME) end },
        { "Reload", reload },
        { useStyles and "Simple view" or "Styled view", function()
            useStyles = not useStyles
            if page and page.toks then
                local p = page
                loading = { url = p.url, top = top }
                build(nil, p.url, { toks = p.toks, top = top, plain = not useStyles,
                    sheets = useStyles and nil or {} })
            end
        end },
        { "-" },
        { "Bookmarks", function() go("firebird:bookmarks") end },
        { "History", function() go("firebird:history") end },
        { "Print page...", printPage },
        { "-" },
        { "Help", function() go(HELP) end },
        { "About Firebird", function()
            ui.message(t, "About Firebird", "Firebird " .. VERSION .. "\nA web browser for Phoenix OS.\n\n\169 Phoenix Software")
        end },
    }
    if page and page.url and not page.url:match("^firebird:") and not page.error then
        local i = bookmarked(page.url)
        table.insert(items, 7, i and { "Remove bookmark", function()
            table.remove(bookmarks, bookmarked(page.url)) saveList("bookmarks", bookmarks)
            status = "Bookmark removed"
        end } or { "\4 Bookmark this page", function()
            table.insert(bookmarks, 1, { url = page.url, title = page.title })
            saveList("bookmarks", bookmarks)
            status = "Bookmarked"
        end })
    end
    local wasLoading = loading and loading.phase == "download" and loading.url
    ui.contextMenu(t, W - 21, 2, items)
    -- the menu took the events while it was open: pick up where loading left off
    if work then os.queueEvent("firebird_work")
    elseif wasLoading and loading and loading.url == wasLoading then go(wasLoading, { history = true }) end
end

layout = function()
    W, H = t.getSize()
    form:clear()
    -- toolbar
    form:add({
        x = 1, y = 1, w = W, h = 1, hit = function() return false end,
        draw = function(_, tt)
            tt.setCursorPos(1, 1)
            tt.setBackgroundColour(colors.gray)
            tt.write((" "):rep(W))
        end,
    })
    local function tool(x, text, fn, on)
        return form:add(ui.button({ x = x, y = 1, w = 3, text = text, bg = colors.gray,
            fg = colors.white, focusable = false, onClick = fn }))
    end
    backBtn = tool(1, "\17", back)
    fwdBtn = tool(4, "\16", forward)
    reloadBtn = tool(7, "@", reload)
    menuBtn = tool(W - 2, "=", menu)
    -- tabs: how many are open; tap for the list, a new tab or closing this one
    tabBtn = form:add(ui.button({ x = W - 5, y = 1, w = 3, text = tostring(#tabs), bg = colors.lightGray,
        fg = colors.black, focusable = false, onClick = function() tabMenu() end }))
    local old = addr and addr.value
    addr = form:add(ui.input({ x = 11, y = 1, w = W - 17, bg = FIELD, fg = colors.black,
        placeholder = "Search or type an address" }))
    if old then addr:set(old) end
    addr.onEnter = function(self)
        local url = toUrl(self.value)
        if url then go(url) end
    end
    addr.onChange = function() suggestBox.pick = nil end
    pageBox.y, pageBox.w, pageBox.h = 2 + stripH(), W, pageHeight()
    form:add(pageBox)
    if #tabs > 1 then form:add(strip) end
    form:add(suggestBox)
    -- status bar
    form:add({
        x = 1, y = H, w = W, h = 1, hit = function() return false end,
        draw = function(_, tt)
            tt.setCursorPos(1, H)
            tt.setBackgroundColour(colors.lightGray)
            tt.setTextColour(colors.gray)
            local s = status
            if loading and loading.phase == "download" then s = "Loading " .. host(loading.url) .. "..."
            elseif loading and loading.phase == "styles" then s = "Loading " .. host(loading.url) .. "'s styles..."
            elseif loading and loading.phase == "read" and loading.url and not loading.url:match("^firebird:") then
                s = ("Reading %s... %d%%"):format(host(loading.url), math.floor((loading.progress or 0) * 100))
            end
            tt.write(ui.fit(" " .. s, W))
        end,
    })
    form:setFocus(pageBox)
end

local function relayout()
    local oldW = W
    layout()
    if page and page.toks and W ~= oldW then
        -- lay the page out again for the new width, keeping roughly the same place
        local frac = (top - 1) / math.max(1, #page.lines)
        local p = html.layout(page.toks, W - 2, { base = page.url, sheets = page.sheets, palette = palette })
        p.toks, p.url, p.sheets, p.post = page.toks, page.url, page.sheets, page.post
        -- keep what's been typed into the page's boxes
        for i, f in ipairs(page.inputs or {}) do
            local n = p.inputs[i]
            if n then n.value, n.checked, n.pick = f.value, f.checked, f.pick end
        end
        page = pad(p)
        scrollTo(math.floor(frac * #page.lines) + 1)
    else
        scrollTo(top)
    end
end

------------------------------------------------------------------ events
local function updateButtons()
    backBtn.fg = at > 1 and colors.white or colors.lightGray
    fwdBtn.fg = at < #hist and colors.white or colors.lightGray
    reloadBtn.text = loading and "\215" or "@"
    if tabBtn then tabBtn.text = #tabs > 9 and "9+" or tostring(#tabs) end
end

local function onEvent(ev, a, b, c, d)
    if ev == "http_success" and loading and a == loading.url and loading.phase == "download" then
        local body = b.readAll() or ""
        local headers = b.getResponseHeaders and b.getResponseHeaders() or {}
        local code = b.getResponseCode and b.getResponseCode() or 200
        b.close()
        gotBody(a, body, headers, code)
    elseif ev == "http_failure" and loading and a == loading.url and loading.phase == "download" then
        if c then
            -- the site answered with an error page (404 and so on): show it
            local body = c.readAll() or ""
            local code, msg = c.getResponseCode()
            local headers = c.getResponseHeaders and c.getResponseHeaders() or {}
            c.close()
            if #trim(body) > 0 then
                gotBody(a, body, headers, code)
                status = code .. " " .. (msg or "")
                return
            end
            build(errorPage(a, "The site said: " .. code .. " " .. (msg or "") .. "."), a)
        else
            local why, hint = explain(b)
            build(errorPage(a, why, hint), a)
        end
    elseif (ev == "http_success" or ev == "http_failure") and loading and loading.wait and a == loading.wait then
        local h = ev == "http_success" and b or nil
        local body
        if h then
            body = h.readAll()
            h.close()
            if body then body = html.fromUtf8(body) end
        elseif c and c.close then c.close() end
        loading.wait = nil
        stepWork(body)
    elseif ev == "firebird_work" then
        stepWork()
    elseif ev == "timer" and page and a == page.refreshTimer then
        page.refreshTimer = nil
        go(page.refresh.url)
    elseif ev == "mouse_drag" and press and not press.bar then
        local dy = press.y - c
        if math.abs(dy) >= 1 then press.moved = true end
        scrollTo(press.top + dy)
    elseif ev == "mouse_up" and press then
        local p = press
        press = nil
        if not p.moved and not p.bar and p.btn == 1 then
            local link = linkAt(b, c)
            editing, editPos = nil, nil
            if link and link < 0 then
                useField(-link)
            elseif link and page.links[link] then go(page.links[link]) end
        end
    end
end

form.onShortcut = function(k)
    if k == keys.l then form:setFocus(addr) addr:selectAll() return true end
    if k == keys.r then reload() return true end
    if k == keys.t then newTab() return true end
    if k == keys.w then closeTab(cur) return true end
    return false
end

layout()
local start = ...
go(start and toUrl(start) or HOME)
while true do
    updateButtons()
    form:draw()
    local ev = table.pack(os.pullEvent())
    local before = form.focus
    if ev[1] == "term_resize" then
        relayout()
    elseif ev[1] == "key" and ev[2] == keys.f5 then
        reload()
    else
        local used = form:event(table.unpack(ev, 1, ev.n))
        -- tapping into the address bar picks the whole address, so typing replaces it
        if ev[1] == "mouse_click" and form.focus == addr and before ~= addr then addr:selectAll() end
        if not used then onEvent(table.unpack(ev, 1, ev.n)) end
    end
end
