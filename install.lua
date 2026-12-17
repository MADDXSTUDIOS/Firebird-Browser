-- Installs a test build of Firebird into Phoenix OS (until it's on the Ember Store).
--   wget run https://raw.githubusercontent.com/MADDXSTUDIOS/Firebird-Browser/dev/install.lua
local BRANCH = ... or "dev"
local BASE = "https://raw.githubusercontent.com/MADDXSTUDIOS/Firebird-Browser/" .. BRANCH .. "/"
local FILES = { "main.lua", "fbhtml.lua", "app.cfg" }

if phoenix and phoenix.isAdmin and not phoenix.isAdmin() then
    if not phoenix.elevate("Install Firebird for everyone on this computer") then
        printError("Firebird needs an administrator to install it.")
        return
    end
end
fs.makeDir("/opt/firebird")
for _, f in ipairs(FILES) do
    write("Downloading " .. f .. "... ")
    local h, err = http.get(BASE .. f .. "?t=" .. os.epoch("utc"), nil, true)
    if not h then printError(err or "failed") return end
    local data = h.readAll()
    h.close()
    local out = fs.open("/opt/firebird/" .. f, "wb")
    out.write(data)
    out.close()
    print("done")
end
print("Firebird is installed. It's in the Start menu under Programs.")
