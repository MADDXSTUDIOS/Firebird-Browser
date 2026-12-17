-- Firebird's page engine: reads HTML and lays it out as coloured text for a
-- CC:Tweaked screen. Used by the browser now, and later by Firebird Host and
-- Firebird Builder, so the same pages look the same everywhere.
--
--   local html = require("fbhtml")
--   local toks = html.parse(source, { utf8 = true, tick = fn })
--   local page = html.layout(toks, width, { base = url, tick = fn })
--     page.lines   { { { text, fg, bg, link }, ... }, ... }  one table per screen row
--     page.links   { [n] = absolute url }
--     page.anchors { [id] = line number }
--     page.title, page.refresh = { delay, url }
--   html.resolve(base, href)  -> absolute url
--
-- `tick` is called every so often during long jobs, so the caller can yield and
-- the computer doesn't get stopped for running too long without a break.

local M = {}

------------------------------------------------------------------ text
-- Characters outside what the CC font has, mapped to something close.
local WIDE = {
    [8216] = "'", [8217] = "'", [8218] = ",", [8219] = "'", [8220] = '"', [8221] = '"', [8222] = '"',
    [8211] = "-", [8212] = "-", [8213] = "-", [8208] = "-", [8209] = "-", [8722] = "-",
    [8230] = "...", [8226] = "\7", [8227] = "\16", [8259] = "-", [8729] = "\7", [9679] = "\7", [9702] = "o",
    [8592] = "<-", [8594] = "->", [8593] = "^", [8595] = "v", [8596] = "<->", [8658] = "=>",
    [8203] = "", [8204] = "", [8205] = "", [8206] = "", [8207] = "", [8288] = "", [65279] = "", [173] = "",
    [8364] = "EUR", [8482] = "TM", [8242] = "'", [8243] = '"', [8260] = "/", [8901] = "\183",
    [8804] = "<=", [8805] = ">=", [8800] = "!=", [8734] = "inf", [8776] = "~", [10003] = "v", [10004] = "v",
    [10005] = "x", [10006] = "x", [10007] = "x", [9733] = "*", [9734] = "*", [9650] = "\30", [9660] = "\31",
    [9654] = "\16", [9664] = "\17", [8239] = " ", [8201] = " ", [8202] = " ", [8194] = " ", [8195] = " ",
    [8196] = " ", [8197] = " ", [8198] = " ", [8199] = " ", [8200] = " ", [12288] = " ",
}
local function cp2cc(cp)
    if cp == 160 then return " " end
    if cp < 128 then
        if cp == 9 or cp == 10 or cp == 13 or cp >= 32 then return string.char(cp) end
        return ""
    end
    if cp < 160 then return "" end
    if cp < 256 then return string.char(cp) end
    local w = WIDE[cp]
    if w then return w end
    if cp >= 0x2500 and cp <= 0x257F then return "-" end   -- box drawing
    if cp >= 0x1F000 or (cp >= 0x2600 and cp <= 0x27BF) or (cp >= 0xFE00 and cp <= 0xFE0F) then
        return ""                                         -- emoji and their modifiers
    end
    return "?"
end
M.char = cp2cc

-- UTF-8 (what nearly every site sends) to the computer's own characters.
local function fromUtf8(s)
    return (s:gsub("[\194-\244][\128-\191]+", function(seq)
        local c = seq:byte(1)
        local n = c >= 240 and 4 or c >= 224 and 3 or 2
        if #seq < n then return "?" end
        local cp = c % (n == 2 and 32 or n == 3 and 16 or 8)
        for i = 2, n do cp = cp * 64 + seq:byte(i) % 64 end
        return cp2cc(cp) .. seq:sub(n + 1)
    end))
end
M.fromUtf8 = fromUtf8

local ENT = {
    amp = 38, lt = 60, gt = 62, quot = 34, apos = 39, nbsp = 160, copy = 169, reg = 174, trade = 8482,
    hellip = 8230, mdash = 8212, ndash = 8211, lsquo = 8216, rsquo = 8217, ldquo = 8220, rdquo = 8221,
    sbquo = 8218, bdquo = 8222, bull = 8226, middot = 183, laquo = 171, raquo = 187, times = 215,
    divide = 247, deg = 176, pound = 163, euro = 8364, yen = 165, cent = 162, sect = 167, para = 182,
    frac12 = 189, frac14 = 188, frac34 = 190, plusmn = 177, micro = 181, iexcl = 161, iquest = 191,
    rarr = 8594, larr = 8592, uarr = 8593, darr = 8595, harr = 8596, rArr = 8658, minus = 8722,
    shy = 173, zwj = 8205, zwnj = 8204, thinsp = 8201, ensp = 8194, emsp = 8195, prime = 8242,
    sup1 = 185, sup2 = 178, sup3 = 179, ordf = 170, ordm = 186, not_ = 172, macr = 175, acute = 180,
    cedil = 184, uml = 168, brvbar = 166, curren = 164, check = 10003, star = 9734, starf = 9733,
    hearts = 9829, le = 8804, ge = 8805, ne = 8800, infin = 8734, asymp = 8776, hyphen = 8208,
    Agrave = 192, Aacute = 193, Acirc = 194, Atilde = 195, Auml = 196, Aring = 197, AElig = 198,
    Ccedil = 199, Egrave = 200, Eacute = 201, Ecirc = 202, Euml = 203, Igrave = 204, Iacute = 205,
    Icirc = 206, Iuml = 207, ETH = 208, Ntilde = 209, Ograve = 210, Oacute = 211, Ocirc = 212,
    Otilde = 213, Ouml = 214, Oslash = 216, Ugrave = 217, Uacute = 218, Ucirc = 219, Uuml = 220,
    Yacute = 221, THORN = 222, szlig = 223, agrave = 224, aacute = 225, acirc = 226, atilde = 227,
    auml = 228, aring = 229, aelig = 230, ccedil = 231, egrave = 232, eacute = 233, ecirc = 234,
    euml = 235, igrave = 236, iacute = 237, icirc = 238, iuml = 239, eth = 240, ntilde = 241,
    ograve = 242, oacute = 243, ocirc = 244, otilde = 245, ouml = 246, oslash = 248, ugrave = 249,
    uacute = 250, ucirc = 251, uuml = 252, yacute = 253, thorn = 254, yuml = 255,
}
ENT["not"] = 172

local function entities(s)
    if not s:find("&", 1, true) then return s end
    return (s:gsub("&(#?[%w]+);?", function(name)
        local cp
        if name:sub(1, 2) == "#x" or name:sub(1, 2) == "#X" then cp = tonumber(name:sub(3), 16)
        elseif name:sub(1, 1) == "#" then cp = tonumber(name:sub(2))
        else cp = ENT[name] end
        if not cp then return nil end -- not one we know: leave it as written
        return cp2cc(cp)
    end))
end
M.entities = entities

------------------------------------------------------------------ parsing
-- Kept as text up to their closing tag (never read as HTML).
local RAW = { script = true, style = true, title = true, textarea = true, xmp = true, plaintext = true }
-- Of those, the ones whose text is any use to us.
local KEEP_RAW = { title = true, textarea = true, xmp = true, plaintext = true, style = true }
local VOID = {
    area = true, base = true, br = true, col = true, embed = true, hr = true, img = true, input = true,
    link = true, meta = true, source = true, track = true, wbr = true, param = true, keygen = true,
}

-- HTML to a flat list of tokens:
--   { "open", tag, attrs, selfClosing }  { "close", tag }  { "text", text }
function M.parse(src, o)
    o = o or {}
    local tick = o.tick
    local decode = o.utf8 ~= false and fromUtf8 or function(s) return s end
    local function clean(s) return entities(decode(s)) end
    local toks, n = {}, 0
    local pos, len, count = 1, #src, 0
    local lower
    local function text(s)
        if s ~= "" then n = n + 1; toks[n] = { "text", clean(s) } end
    end
    while pos <= len do
        count = count + 1
        if tick and count % 300 == 0 then tick(pos / len) end
        local lt = src:find("<", pos, true)
        if not lt then text(src:sub(pos)) break end
        if lt > pos then text(src:sub(pos, lt - 1)) end
        local nx = src:sub(lt + 1, lt + 1)
        if src:sub(lt, lt + 3) == "<!--" then
            local e = src:find("-->", lt + 4, true)
            pos = e and e + 3 or len + 1
        elseif nx == "!" or nx == "?" then
            local e = src:find(">", lt, true)
            pos = e and e + 1 or len + 1
        else
            local slash, name, p = src:match("^<(/?)([%a][%w:%-]*)()", lt)
            if not name then
                text("<")
                pos = lt + 1
            else
                name = name:lower()
                -- attributes, up to the '>' (which may be inside quotes)
                local attrs, self = {}, false
                while true do
                    p = src:match("^[%s/]*()", p)
                    local c = src:sub(p, p)
                    if c == ">" or c == "" then
                        self = src:sub(p - 1, p - 1) == "/"
                        p = p + 1
                        break
                    end
                    local an, ap = src:match("^([^%s=/>]+)()", p)
                    if not an then p = p + 1 else
                        p = ap
                        local v
                        local eq = src:match("^%s*=%s*()", p)
                        if eq then
                            local q = src:sub(eq, eq)
                            if q == '"' or q == "'" then
                                local e = src:find(q, eq + 1, true) or len + 1
                                v = src:sub(eq + 1, e - 1)
                                p = e + 1
                            else
                                local val, vp = src:match("^([^%s>]*)()", eq)
                                v, p = val, vp
                            end
                        end
                        an = an:lower()
                        if attrs[an] == nil then attrs[an] = v and clean(v) or "" end
                    end
                end
                pos = p
                if slash == "/" then
                    n = n + 1; toks[n] = { "close", name }
                else
                    n = n + 1; toks[n] = { "open", name, attrs, self or VOID[name] or false }
                    if RAW[name] and not self then
                        lower = lower or src:lower()
                        local e = lower:find("</" .. name, pos, true)
                        local body = src:sub(pos, (e or len + 1) - 1)
                        if KEEP_RAW[name] then
                            n = n + 1; toks[n] = { "text", clean(body), raw = true }
                        end
                        n = n + 1; toks[n] = { "close", name }
                        if e then
                            local gt = src:find(">", e, true)
                            pos = gt and gt + 1 or len + 1
                        else
                            pos = len + 1
                        end
                    end
                end
            end
        end
    end
    return toks
end

------------------------------------------------------------------ addresses
local function splitUrl(u)
    local scheme, rest = u:match("^(%a[%w+.-]*):(.*)$")
    if not scheme then return nil end
    local host, path = rest:match("^//([^/?#]*)(.*)$")
    return scheme:lower(), host, host and path or rest
end

local function normPath(path)
    local out = {}
    local trailing = path:sub(-1) == "/" or path:match("/%.%.?$")
    for seg in path:gmatch("[^/]+") do
        if seg == ".." then out[#out] = nil
        elseif seg ~= "." then out[#out + 1] = seg end
    end
    local s = "/" .. table.concat(out, "/")
    if trailing and s ~= "/" then s = s .. "/" end
    return s
end

-- An address on a page (href, src, action) made into a full one.
function M.resolve(base, href)
    href = (href or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[\r\n\t]", "")
    if href:match("^%a[%w+.-]*:") then return href end
    local scheme, host, path = splitUrl(base or "")
    if not scheme then return href end
    if href:sub(1, 2) == "//" then return scheme .. ":" .. href end
    if not host then return href end
    local root = scheme .. "://" .. host
    path = path ~= "" and path or "/"
    if href == "" then return root .. path:gsub("#.*$", "") end
    local c = href:sub(1, 1)
    if c == "#" then return root .. path:gsub("#.*$", "") .. href end
    if c == "?" then return root .. path:gsub("[?#].*$", "") .. href end
    local tail = ""
    local hp, extra = href:match("^([^?#]*)(.*)$")
    tail = extra
    if c == "/" then return root .. normPath(hp) .. tail end
    local dir = path:gsub("[?#].*$", ""):match("^(.*/)") or "/"
    return root .. normPath(dir .. hp) .. tail
end

------------------------------------------------------------------ layout
local BLOCK = {}
for t in ([[p div section article header footer nav main aside form fieldset figure figcaption
    address details summary dl dt dd center table thead tbody tfoot tr caption ul ol li pre
    blockquote h1 h2 h3 h4 h5 h6 legend menu dir hgroup search noscript option body html
    textarea output video audio]]):gmatch("%S+") do BLOCK[t] = true end
-- block elements with a blank line around them
local SPACED = { p = true, h1 = true, h2 = true, h3 = true, h4 = true, h5 = true, h6 = true, pre = true,
    blockquote = true, table = true, figure = true, ul = "top", ol = "top", dl = true, fieldset = true }
-- never shown, nor anything in them
local HIDE = { style = true, head = true, svg = true, template = true, iframe = true, object = true, canvas = true,
    math = true, datalist = true, map = true, frameset = true, dialog = true, button = false }
-- which open element a new one of the same kind closes, and how far up it looks
local AUTO = {
    p = { stop = { div = 1, section = 1, article = 1, li = 1, td = 1, th = 1, blockquote = 1, body = 1, form = 1, table = 1 } },
    li = { stop = { ul = 1, ol = 1, menu = 1 } },
    dt = { stop = { dl = 1 }, also = "dd" }, dd = { stop = { dl = 1 }, also = "dt" },
    tr = { stop = { table = 1, thead = 1, tbody = 1, tfoot = 1 } },
    td = { stop = { tr = 1, table = 1 }, also = "th" }, th = { stop = { tr = 1, table = 1 }, also = "td" },
    option = { stop = { select = 1, datalist = 1 } },
    thead = { stop = { table = 1 }, also = "tbody" }, tbody = { stop = { table = 1 }, also = "thead" },
}
-- a block that starts ends an open <p>
local CLOSES_P = {}
for t in ([[div section article header footer nav main aside form fieldset figure address details dl
    table ul ol pre blockquote h1 h2 h3 h4 h5 h6 hr menu center]]):gmatch("%S+") do CLOSES_P[t] = true end

local INPUT_TEXT = { text = 1, search = 1, email = 1, url = 1, tel = 1, password = 1, number = 1,
    date = 1, ["datetime-local"] = 1, month = 1, week = 1, time = 1, [""] = 1 }

local function hidden(attrs)
    if attrs.hidden then return true end
    if attrs["aria-hidden"] == "true" then return true end
    local st = attrs.style
    if st and (st:find("display%s*:%s*none") or st:find("visibility%s*:%s*hidden")) then return true end
    return false
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

------------------------------------------------------------------ styles (a little CSS)
-- Firebird understands the simple, visual parts of CSS: colours, backgrounds, boxes
-- with padding and a coloured top or side, centring, hiding things, list bullets and
-- capitals. Everything else (sizes, fonts, layouts, animations...) is ignored.

local NAMED = {
    black = 0x000000, white = 0xFFFFFF, red = 0xFF0000, green = 0x008000, blue = 0x0000FF,
    yellow = 0xFFFF00, orange = 0xFFA500, purple = 0x800080, gray = 0x808080, grey = 0x808080,
    silver = 0xC0C0C0, lime = 0x00FF00, navy = 0x000080, teal = 0x008080, maroon = 0x800000,
    aqua = 0x00FFFF, cyan = 0x00FFFF, fuchsia = 0xFF00FF, magenta = 0xFF00FF, olive = 0x808000,
    pink = 0xFFC0CB, brown = 0xA52A2A, gold = 0xFFD700, darkgray = 0xA9A9A9, darkgrey = 0xA9A9A9,
    lightgray = 0xD3D3D3, lightgrey = 0xD3D3D3, whitesmoke = 0xF5F5F5, gainsboro = 0xDCDCDC,
    darkblue = 0x00008B, darkred = 0x8B0000, darkgreen = 0x006400, crimson = 0xDC143C,
    tomato = 0xFF6347, coral = 0xFF7F50, salmon = 0xFA8072, skyblue = 0x87CEEB,
    lightblue = 0xADD8E6, steelblue = 0x4682B4, royalblue = 0x4169E1, dodgerblue = 0x1E90FF,
    darkorange = 0xFF8C00, indigo = 0x4B0082, violet = 0xEE82EE, beige = 0xF5F5DC,
    ivory = 0xFFFFF0, khaki = 0xF0E68C, tan = 0xD2B48C, chocolate = 0xD2691E, slategray = 0x708090,
    dimgray = 0x696969, dimgrey = 0x696969, lightyellow = 0xFFFFE0, lightgreen = 0x90EE90,
    forestgreen = 0x228B22, seagreen = 0x2E8B57, firebrick = 0xB22222, aliceblue = 0xF0F8FF,
    ghostwhite = 0xF8F8FF, snow = 0xFFFAFA, linen = 0xFAF0E6, midnightblue = 0x191970,
}

local WANTED = {
    color = true, ["background-color"] = true, background = true, display = true,
    visibility = true, ["text-align"] = true, ["list-style"] = true, ["list-style-type"] = true,
    padding = true, ["padding-top"] = true, ["padding-bottom"] = true, ["padding-left"] = true,
    ["padding-right"] = true, ["border-top"] = true, ["border-left"] = true,
    ["border-top-color"] = true, ["border-left-color"] = true, ["text-transform"] = true,
    margin = true, ["margin-top"] = true, ["margin-bottom"] = true, gap = true, ["row-gap"] = true,
}

local function decls(body, into)
    into = into or {}
    for d in (body .. ";"):gmatch("([^;]*);") do
        local k, v = d:match("^%s*([%w%-]+)%s*:%s*(.-)%s*$")
        if k then
            k = k:lower()
            v = v:gsub("%s*!%s*important%s*$", "")
            if WANTED[k] or k:sub(1, 2) == "--" then into[k] = v end
        end
    end
    return into
end

-- One compound selector ("a.big#top") to { tag =, classes = {}, id = }, or nil if
-- it uses something Firebird doesn't match (attributes, :hover...).
local function compound(sel)
    if sel == "" then return nil end
    if sel == ":root" then return { tag = "html", classes = {} } end
    if sel:find("[%[:]") then return nil end
    local c = { classes = {} }
    local tag = sel:match("^([%a][%w%-]*)")
    if tag then c.tag = tag:lower() elseif sel:sub(1, 1) == "*" then sel = sel:sub(2) end
    for kind, name in sel:gmatch("([%.#])([%w%-_]+)") do
        if kind == "." then c.classes[#c.classes + 1] = name else c.id = name end
    end
    return c
end

-- A style sheet's text to rules. Rules inside @media and the like are skipped.
function M.css(text, sheet)
    sheet = sheet or { rules = {}, byId = {}, byClass = {}, byTag = {}, any = {}, vars = {}, n = 0 }
    text = text:gsub("/%*.-%*/", "")
    local pos, len = 1, #text
    while pos <= len do
        pos = text:match("^%s*()", pos)
        if pos > len then break end
        if text:sub(pos, pos) == "@" then
            -- an @ rule: skip to its ';' or over its whole { } block
            local semi, brace = text:find(";", pos, true), text:find("{", pos, true)
            if brace and (not semi or brace < semi) then
                local depth, p = 0, brace
                while p <= len do
                    local c = text:sub(p, p)
                    if c == "{" then depth = depth + 1 elseif c == "}" then
                        depth = depth - 1
                        if depth == 0 then break end
                    end
                    p = text:find("[{}]", p + 1) or len + 1
                end
                pos = p + 1
            else
                pos = (semi or len) + 1
            end
        else
            local open = text:find("{", pos, true)
            if not open then break end
            local close = text:find("}", open, true) or len
            local selText = text:sub(pos, open - 1)
            local body = text:sub(open + 1, close - 1)
            pos = close + 1
            local d = decls(body)
            if next(d) then
                for one in selText:gmatch("[^,]+") do
                    one = one:gsub("^%s+", ""):gsub("%s+$", "")
                    if one:find("^:root") or one == "html" or one == "body" then
                        for k, v in pairs(d) do if k:sub(1, 2) == "--" then sheet.vars[k] = v end end
                    end
                    if not one:find("[+~]") then
                        local parts, ok = {}, true
                        for piece in one:gsub(">", " "):gmatch("%S+") do
                            local c = compound(piece)
                            if not c then ok = false break end
                            parts[#parts + 1] = c
                        end
                        if ok and #parts > 0 then
                            local spec = 0
                            for _, c in ipairs(parts) do
                                spec = spec + (c.id and 100 or 0) + #c.classes * 10 + (c.tag and c.tag ~= "html" and 1 or 0)
                            end
                            sheet.n = sheet.n + 1
                            local r = { parts = parts, spec = spec, order = sheet.n, decls = d }
                            local last = parts[#parts]
                            if last.id then
                                sheet.byId[last.id] = sheet.byId[last.id] or {}
                                table.insert(sheet.byId[last.id], r)
                            elseif last.classes[1] then
                                local k = last.classes[1]
                                sheet.byClass[k] = sheet.byClass[k] or {}
                                table.insert(sheet.byClass[k], r)
                            elseif last.tag then
                                sheet.byTag[last.tag] = sheet.byTag[last.tag] or {}
                                table.insert(sheet.byTag[last.tag], r)
                            else
                                table.insert(sheet.any, r)
                            end
                        end
                    end
                end
            end
        end
    end
    return sheet
end

-- Style sheets a page uses: { inline = { css text }, links = { url } }
function M.styleSources(toks, base)
    local out = { inline = {}, links = {} }
    local inStyle = false
    for _, tok in ipairs(toks) do
        if tok[1] == "open" and tok[2] == "style" then inStyle = true
        elseif tok[1] == "close" and tok[2] == "style" then inStyle = false
        elseif tok[1] == "text" and inStyle then out.inline[#out.inline + 1] = tok[2]
        elseif tok[1] == "open" and tok[2] == "base" and tok[3].href then base = M.resolve(base, tok[3].href)
        elseif tok[1] == "open" and tok[2] == "link" then
            local a = tok[3]
            local rel = (a.rel or ""):lower()
            local media = (a.media or "all"):lower()
            if rel:find("stylesheet") and not rel:find("alternate") and a.href
                and (media:find("all") or media:find("screen")) then
                out.links[#out.links + 1] = M.resolve(base, a.href)
            end
        end
    end
    return out
end

local function matches(c, el)
    if c.tag and c.tag ~= el.tag then return false end
    if c.id and c.id ~= el.id then return false end
    for _, k in ipairs(c.classes) do if not el.cls[k] then return false end end
    return true
end

local function unit(v)
    if not v then return 0 end
    local n, u = v:match("^(-?[%d%.]+)(%a*)")
    n = tonumber(n)
    if not n then return 0 end
    if u == "em" or u == "rem" then n = n * 16 end
    return n
end

-- the same colour, lighter (for dark backgrounds) or darker (for light ones)
local LIGHTER = {
    [colors.blue] = colors.lightBlue, [colors.purple] = colors.magenta, [colors.red] = colors.pink,
    [colors.green] = colors.lime, [colors.gray] = colors.lightGray, [colors.black] = colors.white,
    [colors.orange] = colors.yellow, [colors.cyan] = colors.lightBlue, [colors.brown] = colors.orange,
    [colors.magenta] = colors.pink,
}
local DARKER = {
    [colors.lightBlue] = colors.blue, [colors.magenta] = colors.purple, [colors.pink] = colors.red,
    [colors.lime] = colors.green, [colors.lightGray] = colors.gray, [colors.white] = colors.black,
    [colors.yellow] = colors.brown, [colors.orange] = colors.brown, [colors.cyan] = colors.blue,
}

local function luminance(rgb)
    local r, g, b = math.floor(rgb / 65536) % 256, math.floor(rgb / 256) % 256, rgb % 256
    return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
end

function M.layout(toks, width, o)
    o = o or {}
    local tick = o.tick
    local C = o.colours or {}
    local TEXT, BG = C.text or colors.black, C.bg or colors.white
    local LINK, H1, H3 = C.link or colors.blue, C.heading or colors.orange, C.subheading or colors.red
    local DIM, BOX = C.dim or colors.gray, C.box or colors.lightGray
    width = math.max(8, width)

    -- the screen's 16 colours (for matching a site's colours to the nearest)
    local pal = o.palette
    if not pal then
        pal = {}
        for i = 0, 15 do
            local c = 2 ^ i
            local r, g, b = term.nativePaletteColour(c)
            pal[c] = math.floor(r * 255 + 0.5) * 65536 + math.floor(g * 255 + 0.5) * 256 + math.floor(b * 255 + 0.5)
        end
    end
    local function nearest(rgb, avoid)
        local r, g, b = math.floor(rgb / 65536) % 256, math.floor(rgb / 256) % 256, rgb % 256
        local best, bd, second, sd
        for c, v in pairs(pal) do
            local dr, dg, db = r - math.floor(v / 65536) % 256, g - math.floor(v / 256) % 256, b - v % 256
            local d = dr * dr * 3 + dg * dg * 4 + db * db * 2
            if not bd or d < bd then best, bd, second, sd = c, d, best, bd
            elseif not sd or d < sd then second, sd = c, d end
        end
        if avoid and best == avoid then return second end
        return best
    end
    -- text that would be hard to read on its background gets a colour that isn't
    local readable = {}
    local function legible(fg, bg)
        local key = fg * 65536 + bg
        local v = readable[key]
        if v then return v end
        v = fg
        local lb = luminance(pal[bg] or 0)
        local partner = (lb < 0.5 and LIGHTER or DARKER)[fg]
        if math.abs(luminance(pal[fg] or 0) - lb) < 0.28 and partner
            and math.abs(luminance(pal[partner] or 0) - lb) >= 0.28 then
            v = partner
        elseif math.abs(luminance(pal[fg] or 0) - lb) < 0.28 then
            local best, bd
            for c, rgb in pairs(pal) do
                if math.abs(luminance(rgb) - lb) >= 0.4 then
                    local d = math.abs(luminance(rgb) - luminance(pal[fg] or 0))
                    -- keep the colour's character: prefer close in hue too
                    local a, b2 = pal[fg] or 0, rgb
                    local dr = math.abs(math.floor(a / 65536) % 256 - math.floor(b2 / 65536) % 256)
                    local dg = math.abs(math.floor(a / 256) % 256 - math.floor(b2 / 256) % 256)
                    local db = math.abs(a % 256 - b2 % 256)
                    d = d * 255 + dr + dg + db
                    if not bd or d < bd then best, bd = c, d end
                end
            end
            v = best or fg
        end
        readable[key] = v
        return v
    end

    -- style sheets
    local sheets = o.sheets or {}
    local vars = {}
    for _, sh in ipairs(sheets) do for k, v in pairs(sh.vars) do vars[k] = v end end
    local function resolveVars(v, depth)
        if not v or not v:find("var%(") or (depth or 0) > 5 then return v end
        return resolveVars(v:gsub("var%(%s*(%-%-[%w%-]+)%s*,?%s*([^)]*)%)", function(name, fb)
            return vars[name] or (fb ~= "" and fb) or ""
        end), (depth or 0) + 1)
    end
    local function colour(v)
        v = resolveVars(v)
        if not v then return nil end
        v = v:lower()
        local hex = v:match("#(%x+)")
        if hex then
            if #hex == 3 or #hex == 4 then
                return tonumber(hex:sub(1, 1):rep(2) .. hex:sub(2, 2):rep(2) .. hex:sub(3, 3):rep(2), 16)
            elseif #hex == 6 or #hex == 8 then
                if #hex == 8 and tonumber(hex:sub(7, 8), 16) < 64 then return nil end
                return tonumber(hex:sub(1, 6), 16)
            end
            return nil
        end
        local r, g, b, a = v:match("rgba?%(%s*([%d%.]+)%s*[, ]%s*([%d%.]+)%s*[, ]%s*([%d%.]+)%s*[,/]?%s*([%d%.]*)")
        if r then
            if a ~= "" and tonumber(a) and tonumber(a) < 0.25 then return nil end
            return math.floor(tonumber(r)) * 65536 + math.floor(tonumber(g)) * 256 + math.floor(tonumber(b))
        end
        for word in v:gmatch("[%a]+") do
            if NAMED[word] then return NAMED[word] end
            if word == "transparent" or word == "none" or word == "inherit" then return nil end
        end
    end
    local function styleOf(tag, attrs, stack)
        if #sheets == 0 and not attrs.style then return nil end
        local cls = {}
        for c in (attrs.class or ""):gmatch("%S+") do cls[c] = true end
        local el = { tag = tag, cls = cls, id = attrs.id }
        local found = {}
        local function try(list)
            if not list then return end
            for _, r in ipairs(list) do
                local parts = r.parts
                if matches(parts[#parts], el) then
                    -- the rest of the selector must match ancestors, in order
                    local need, i = #parts - 1, #stack
                    while need > 0 and i >= 1 do
                        local anc = stack[i].el
                        if anc and matches(parts[need], anc) then need = need - 1 end
                        i = i - 1
                    end
                    if need == 0 then found[#found + 1] = r end
                end
            end
        end
        for _, sh in ipairs(sheets) do
            if attrs.id then try(sh.byId[attrs.id]) end
            for c in pairs(cls) do try(sh.byClass[c]) end
            try(sh.byTag[tag])
            try(sh.any)
        end
        table.sort(found, function(a, b)
            if a.spec ~= b.spec then return a.spec < b.spec end
            return a.order < b.order
        end)
        local cs = {}
        for _, r in ipairs(found) do for k, v in pairs(r.decls) do cs[k] = v end end
        if attrs.style then decls(attrs.style, cs) end
        return cs, el
    end

    local page = { lines = {}, links = {}, anchors = {}, bg = BG, forms = {}, inputs = {} }
    local lines = page.lines
    local base = o.base or ""
    local cur, x = {}, 0         -- the line being built, and how wide it is so far
    local space = false          -- a space is due before the next word
    local blankDone = true       -- the last line pushed was blank (or there's nothing yet)
    local base0 = { fg = TEXT, bg = BG, indent = 0, right = 0 }
    local stack = { base0 }
    local st = base0
    -- a form field: drawn as a box that the browser fills in (link = -its number)
    local function field(f)
        f.form = st.form
        page.inputs[#page.inputs + 1] = f
        return -#page.inputs
    end
    local title
    local mark                   -- a list item's bullet, put down with its first words
    local prefix = 0             -- how much of the line is indent (for centring)

    local function lineW() return width - (st.right or 0) end
    local function put(s, fg, bg, link)
        if s == "" then return end
        if fg ~= bg and s:find("%w") then fg = legible(fg, bg) end
        local last = cur[#cur]
        if last and last[2] == fg and last[3] == bg and last[4] == link then
            last[1] = last[1] .. s
        else
            cur[#cur + 1] = { s, fg, bg, link }
        end
        x = x + #s
    end
    local function startLine()
        if x ~= 0 then return end
        if mark then
            put((" "):rep(mark[2]), st.fg, st.bg)
            put(mark[1], st.markFg or DIM, st.bg)
            mark = nil
        elseif st.quote then
            -- a bar down the side of quotes
            put((" "):rep(math.max(0, st.indent - 2)), st.fg, st.bg)
            put("\149 ", st.quoteFg or DIM, st.bg)
        elseif st.indent > 0 then
            put((" "):rep(st.indent), st.fg, st.bg)
        end
        prefix = x
    end
    local function pushLine(l)
        l.fill, l.fx = st.fill, st.fillL
        lines[#lines + 1] = l
    end
    local function newline()
        local empty = #cur == 0
        if not empty then
            empty = true
            for _, s in ipairs(cur) do if s[1]:find("%S") then empty = false break end end
        end
        if empty then
            pushLine({})
            blankDone = true
        else
            if st.align == "center" or st.align == "right" then
                local room = lineW() - x
                local pad = st.align == "center" and math.floor(room / 2) or room
                if pad > 0 then
                    -- after the indent
                    local n, at = 0, 1
                    while at <= #cur and n < prefix do n = n + #cur[at][1] at = at + 1 end
                    table.insert(cur, at, { (" "):rep(pad), st.fg, st.bg })
                end
            end
            pushLine(cur)
            blankDone = false
        end
        cur, x, space, prefix = {}, 0, false, 0
    end
    local function breakLine()
        mark = nil -- a list item with nothing of its own before the next block: no bullet
        if x > 0 then
            -- an indent with no words after it doesn't make a line
            local only = true
            for _, s in ipairs(cur) do if s[1]:find("%S") and s[1] ~= "\149 " then only = false end end
            if only then cur, x, space, prefix = {}, 0, false, 0 else newline() end
        end
        space = false
    end
    local function blank()
        breakLine()
        if not blankDone then pushLine({}); blankDone = true end
    end

    local function word(w, s)
        local need = (space and x > 0) and 1 or 0
        local W = lineW()
        if #w + need > W - x and x > prefix and x > 0 then
            newline()
            need = 0
        end
        startLine()
        if need == 1 and x > prefix then
            local last = cur[#cur]
            -- the space takes the background of the text either side only when both match
            -- the space takes the background and link of the text either side only when both match
            local same = last and last[3] == s.bg and last[4] == s.link
            put(" ", s.fg, same and s.bg or st.bg, same and s.link or nil)
        end
        space = false
        if s.upper then w = w:upper() end
        -- longer than a whole line: break it up
        while #w > W - x do
            local room = W - x
            if room <= 0 then newline() startLine() room = W - x end
            if room <= 0 then break end
            put(w:sub(1, room), s.fg, s.bg, s.link)
            w = w:sub(room + 1)
            if #w > 0 then newline() startLine() end
        end
        put(w, s.fg, s.bg, s.link)
    end

    local function textRun(t, s)
        if s.skip then return end
        if s.pre then
            t = t:gsub("\r\n?", "\n"):gsub("\t", "    ")
            local first = true
            for piece in (t .. "\n"):gmatch("([^\n]*)\n") do
                if not first then newline() end
                first = false
                startLine()
                while #piece > lineW() - x do
                    local room = math.max(1, lineW() - x)
                    put(piece:sub(1, room), s.fg, s.bg, s.link)
                    piece = piece:sub(room + 1)
                    newline() startLine()
                end
                put(piece, s.fg, s.bg, s.link)
            end
            return
        end
        if t:find("^%s") then space = true end
        for w in t:gmatch("%S+") do word(w, s) space = true end
        if not t:find("%s$") then space = false end
    end

    local function push(tag)
        local s = setmetatable({ tag = tag }, { __index = st })
        stack[#stack + 1] = s
        st = s
        return s
    end
    local function popTo(i)
        for j = #stack, i, -1 do
            local s = stack[j]
            stack[j] = nil
            st = stack[#stack]
            local f = rawget(s, "onClose")
            if f then f(s) end
        end
        st = stack[#stack]
    end
    local function findOpen(tag, stop, also)
        for i = #stack, 2, -1 do
            local t = stack[i].tag
            if t == tag or t == also then return i end
            if stop and stop[t] then return nil end
        end
    end

    local lastMarginBottom = 0
    -- a box with its own background: a band across the page (inset inside other boxes)
    local function openBox(s, parent, bg, cs)
        local last = lines[#lines]
        local mt = unit(cs["margin-top"]) 
        if cs.margin then mt = math.max(mt, unit(resolveVars(cs.margin):match("%S+"))) end
        if last and last.fill and last.fill ~= parent.fill
            and ((parent.gapPx or 0) >= 8 or mt >= 8 or lastMarginBottom >= 8) then
            -- two boxes in a row: a gap between them
            st = parent
            pushLine({})
            st = s
        end
        local left = parent.indent
        s.fill, s.fillL, s.bg, s.box = bg, left, bg, true
        if s.fg == parent.fg and not cs.color then s.fg = legible(parent.fg, bg) end
        local pt, pb = unit(cs["padding-top"]), unit(cs["padding-bottom"])
        local pl, pr = unit(cs["padding-left"]), unit(cs["padding-right"])
        if cs.padding then
            local v = {}
            for w in resolveVars(cs.padding):gmatch("%S+") do v[#v + 1] = unit(w) end
            local t1, r1, b1, l1 = v[1] or 0, v[2] or v[1] or 0, v[3] or v[1] or 0, v[4] or v[2] or v[1] or 0
            if not cs["padding-top"] then pt = t1 end
            if not cs["padding-bottom"] then pb = b1 end
            if not cs["padding-left"] then pl = l1 end
            if not cs["padding-right"] then pr = r1 end
        end
        -- a coloured top edge: a thin bar across the top of the box
        local top = cs["border-top-color"] or cs["border-top"]
        local tc = top and colour(top)
        if tc then
            local c = nearest(tc, bg)
            pushLine({ { ("\131"):rep(math.max(1, lineW() - left)), c, bg } })
        end
        local lc = cs["border-left-color"] or cs["border-left"]
        lc = lc and colour(lc)
        if lc then s.quote, s.quoteFg = true, nearest(lc, bg) pl = math.max(pl, 16) end
        s.padBottom = pb >= 12 and 1 or 0
        for _ = 1, (pt >= 12 and 1 or 0) do pushLine({}) end
        local mb = unit(cs["margin-bottom"])
        if cs.margin then
            local v = {}
            for w in resolveVars(cs.margin):gmatch("%S+") do v[#v + 1] = unit(w) end
            mb = math.max(mb, v[3] or v[1] or 0)
        end
        s.marginBottom = mb
        s.indent = left + (pl >= 6 and math.max(1, math.floor(pl / 12 + 0.5)) or 0) + (lc and 2 or 0)
        s.right = (parent.right or 0) + (pr >= 6 and math.max(1, math.floor(pr / 12 + 0.5)) or 0)
        blankDone = true
    end

    local listDepth = 0
    local count = 0
    lastMarginBottom = 0
    for _, tok in ipairs(toks) do
        count = count + 1
        if tick and count % 400 == 0 then tick(count / #toks) end
        local kind, tag = tok[1], tok[2]
        if kind == "text" then
            if st.optRef then st.optRef.text = st.optRef.text .. tok[2]
            elseif st.title then title = (title or "") .. tok[2]
            elseif tok.raw and st.tag == "style" then -- style sheet text: not shown
            elseif st.textarea then
                local f = page.inputs[-st.textarea]
                if f then f.value = (tok[2]:gsub("^\r?\n", "")) end
            else textRun(tok[2], st) end
        elseif kind == "open" then
            local attrs = tok[3]
            -- an element that closes one still open (<li> after <li>, <p> before <div>)
            local auto = AUTO[tag]
            if auto then
                local i = findOpen(tag, auto.stop, auto.also)
                if i then popTo(i) end
            end
            if CLOSES_P[tag] then
                local i = findOpen("p", AUTO.p.stop)
                if i then popTo(i) end
            end
            if attrs.id and not page.anchors[attrs.id] then page.anchors[attrs.id] = #lines + 1 end
            if attrs.name and tag == "a" and not page.anchors[attrs.name] then page.anchors[attrs.name] = #lines + 1 end

            local parent = st
            local cs, el
            if not st.skip and not tok[4] then cs, el = styleOf(tag, attrs, stack) end
            cs = cs or {}
            local disp = cs.display and cs.display:lower() or nil
            local isBlock = BLOCK[tag]
            if disp then
                if disp == "none" then isBlock = false
                elseif disp:find("^inline") then isBlock = false
                elseif disp == "block" or disp:find("flex") or disp:find("grid") or disp == "list-item" or disp == "table" then
                    isBlock = true
                end
            end
            if tag == "html" or tag == "body" then isBlock = false end

            local s = tok[4] and st or push(tag)
            if not tok[4] then s.el, s.isBlock = el, isBlock end
            if tag == "option" and st.selectField then
                local f = page.inputs[-st.selectField]
                local opt = { value = attrs.value, text = "" }
                f.options[#f.options + 1] = opt
                if attrs.selected then f.pick = #f.options end
                s.optRef = opt
            end
            if tag == "title" and not title then s.title = true end
            if not st.skip then
                local ls = cs["list-style-type"] or cs["list-style"]
                if ls and ls:find("none") then s.nolist = true end
                if HIDE[tag] or hidden(attrs) or disp == "none" or (cs.visibility and cs.visibility:find("hidden")) then
                    if not tok[4] then s.skip = true end
                elseif tag == "title" then
                elseif tag == "base" and attrs.href then
                    base = M.resolve(base, attrs.href)
                elseif tag == "meta" then
                    local he = (attrs["http-equiv"] or ""):lower()
                    if he == "refresh" and attrs.content then
                        local d, u = attrs.content:match("^%s*(%d*)[^;]*;?%s*[uU][rR][lL]%s*=%s*['\"]?([^'\"]+)")
                        if u then page.refresh = { delay = tonumber(d) or 0, url = M.resolve(base, u) } end
                    end
                elseif isBlock then
                    local sp = SPACED[tag]
                    if sp == true or (sp == "top" and listDepth == 0) then blank() else breakLine() end
                    local al = (attrs.align or ""):lower()
                    if tag == "center" or al == "center" then s.align = "center"
                    elseif al == "right" then s.align = "right" end
                    if tag == "h1" or tag == "h2" then s.fg = H1
                    elseif tag:match("^h[3-6]$") then s.fg = H3
                    elseif tag == "pre" then s.pre, s.bg = true, BOX
                    elseif tag == "blockquote" then s.indent, s.quote, s.fg = st.indent + 2, true, DIM
                    elseif tag == "ul" or tag == "ol" or tag == "menu" or tag == "dir" then
                        listDepth = listDepth + 1
                        s.list = tag == "ol" and "ol" or "ul"
                        s.n = tonumber(attrs.start or "") or 1
                        s.indent = st.indent + (listDepth > 1 and 2 or 0)
                        s.onClose = function() listDepth = listDepth - 1 end
                    elseif tag == "li" then
                        local m = "\7 "
                        local list
                        for i = #stack, 1, -1 do if rawget(stack[i], "list") then list = stack[i] break end end
                        if list and list.list == "ol" then
                            m = tostring(tonumber(attrs.value or "") or list.n) .. ". "
                            list.n = (tonumber(attrs.value or "") or list.n) + 1
                        end
                        breakLine()
                        if not s.nolist then
                            mark = { m, st.indent }
                            s.indent = st.indent + #m
                        end
                    elseif tag == "dd" then s.indent = st.indent + 2
                    elseif tag == "textarea" then
                        s.textarea = field({ type = "textarea", name = attrs.name, value = "" })
                        word((" "):rep(math.min(30, lineW() - st.indent - 2)), { fg = TEXT, bg = BOX, link = s.textarea })
                        space = true
                    elseif tag == "form" then
                        page.forms[#page.forms + 1] = {
                            action = M.resolve(base, attrs.action or ""),
                            method = (attrs.method or "get"):lower(),
                        }
                        s.form = #page.forms
                    elseif tag == "option" then s.skip = true
                    elseif tag == "tr" then s.cells = 0
                    end
                elseif tag == "td" or tag == "th" then
                    -- cells on one line, with a gap between them
                    local row
                    for i = #stack, 1, -1 do if rawget(stack[i], "cells") then row = stack[i] break end end
                    if row then
                        if row.cells > 0 and x > 0 then put("  ", st.fg, st.bg) end
                        row.cells = row.cells + 1
                    end
                    space = false
                    if tag == "th" then s.fg = s.link and s.fg or H3 end
                elseif tag == "br" then
                    if x == 0 then pushLine({}); blankDone = true else newline() end
                elseif tag == "hr" then
                    breakLine()
                    pushLine({ { (" "):rep(st.indent) .. ("\140"):rep(math.max(1, lineW() - st.indent)), BOX, st.bg } })
                    blankDone = false
                elseif tag == "a" and attrs.href and not attrs.href:lower():match("^%s*javascript:") then
                    local url = M.resolve(base, attrs.href)
                    page.links[#page.links + 1] = url
                    s.link, s.fg = #page.links, LINK
                elseif tag == "img" then
                    local alt = trim(attrs.alt or "")
                    if alt ~= "" then textRun("[" .. alt .. "]", { fg = st.link and st.fg or DIM, bg = st.bg, link = st.link })
                        space = true
                    elseif st.link then textRun("[image]", st) space = true end
                elseif tag == "input" then
                    local ty = (attrs.type or ""):lower()
                    local v = attrs.value or ""
                    local f = { type = ty, name = attrs.name, value = v, checked = attrs.checked ~= nil,
                        placeholder = attrs.placeholder }
                    if ty == "hidden" then
                        field(f)
                    elseif ty == "submit" or ty == "button" or ty == "reset" or ty == "image" then
                        local label = trim(v ~= "" and v or attrs.alt or (ty == "reset" and "Reset" or "Submit"))
                        if ty == "image" then f.type = "submit" end
                        word(" " .. label .. " ", { fg = TEXT, bg = BOX, link = field(f) })
                        space = true
                    elseif ty == "checkbox" or ty == "radio" then
                        word(ty == "radio" and "( )" or "[ ]", { fg = TEXT, bg = BOX, link = field(f) })
                        space = true
                    elseif INPUT_TEXT[ty] then
                        if f.type == "" then f.type = "text" end
                        local size = math.max(12, math.min(28, tonumber(attrs.size or "") or 20))
                        word((" "):rep(math.min(size, lineW() - st.indent - 2)), { fg = TEXT, bg = BOX, link = field(f) })
                        space = true
                    end
                elseif tag == "button" then
                    local ty = (attrs.type or "submit"):lower()
                    s.bg, s.fg = BOX, TEXT
                    s.link = field({ type = ty == "submit" and "submit" or "button", name = attrs.name, value = attrs.value or "" })
                elseif tag == "select" then
                    s.skip = true
                    s.selectField = field({ type = "select", name = attrs.name, options = {}, pick = 1 })
                    word((" "):rep(14), { fg = TEXT, bg = BOX, link = s.selectField })
                    space = true
                elseif tag == "code" or tag == "kbd" or tag == "samp" or tag == "tt" then
                    if not st.pre then s.bg = BOX end
                elseif tag == "mark" then s.bg = colors.yellow
                elseif tag == "del" or tag == "s" or tag == "strike" then s.fg = DIM
                end

                -- the page's own styles, on top
                if not s.skip and not tok[4] and next(cs) then
                    local bgv = cs["background-color"] or cs.background
                    local bgc = bgv and colour(bgv)
                    if (tag == "html" or tag == "body") then
                        if bgc and #lines == 0 then
                            page.bg = nearest(bgc)
                            s.bg = page.bg
                            base0.bg = page.bg
                        end
                    elseif bgc then
                        local c = nearest(bgc, isBlock and (parent.fill or page.bg) or parent.bg)
                        if isBlock then openBox(s, parent, c, cs) else s.bg = c end
                    elseif isBlock and (cs["border-left"] or cs["border-left-color"]) and colour(cs["border-left-color"] or cs["border-left"]) then
                        s.quote, s.quoteFg = true, nearest(colour(cs["border-left-color"] or cs["border-left"]), st.bg)
                        s.indent = s.indent + 2
                    end
                    local fc = cs.color and colour(cs.color)
                    if fc then s.fg = nearest(fc) end
                    local ta = cs["text-align"]
                    if ta and isBlock then
                        ta = ta:lower()
                        s.align = (ta:find("center") and "center") or (ta:find("right") and "right") or nil
                    end
                    local g = cs.gap or cs["row-gap"]
                    if g then s.gapPx = unit(resolveVars(g)) end
                    local tt = cs["text-transform"]
                    if tt then s.upper = tt:find("uppercase") and true or nil end
                    if tag == "li" and s.nolist and mark then mark = nil s.indent = st.indent end
                end
                if tag == "li" and mark then s.markFg = s.fg ~= TEXT and s.fg or DIM end
            end
        else -- close
            local i
            if tag == "p" or AUTO[tag] then
                local auto = AUTO[tag]
                i = findOpen(tag, auto and auto.stop, auto and auto.also)
            else
                i = findOpen(tag)
            end
            if i then
                local closing = stack[i]
                local block = rawget(closing, "isBlock")
                if not closing.skip and block then
                    -- finish the last line inside the element (in its colours)
                    breakLine()
                    if rawget(closing, "box") then
                        st = closing
                        for _ = 1, closing.padBottom or 0 do pushLine({}) end
                    end
                end
                popTo(i)
                if not closing.skip and block then
                    local sp = SPACED[tag]
                    if rawget(closing, "box") then
                        blankDone = false
                        lastMarginBottom = closing.marginBottom or 0
                    elseif sp == true or (sp == "top" and listDepth == 0) then blank() else breakLine() end
                end
            elseif tag == "p" then
                breakLine()
            elseif tag == "br" then
                newline()
            end
        end
    end
    breakLine()
    -- no blank lines at the end
    while #lines > 0 and #lines[#lines] == 0 and not lines[#lines].fill do lines[#lines] = nil end
    page.title = title and trim(title:gsub("%s+", " ")) or nil
    page.base = base
    return page
end

return M
