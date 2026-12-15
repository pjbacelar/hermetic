-- Hermetic: keyboard window management for macOS, built on Hammerspoon.
-- Settings live in hs.settings ("hermetic.v1") and are edited in the Hermetic window
-- (menu bar > Open Settings…, /Applications/Hermetic.app, or `open hammerspoon://hermetic`).
-- Usable area = screen:frame() (excludes menu bar and Dock). Positions are fractions of it.

require("hs.ipc") -- lets the `hs` CLI talk to this config
-- Hermetic ships its own copy of Hammerspoon and updates it with the app, so the engine never self-updates.
if hs.automaticallyCheckForUpdates then hs.automaticallyCheckForUpdates(false) end

-- Never show Hammerspoon's own console; reopening the app opens Hermetic instead (set below).
hs.openConsoleOnDockClick(false)
hs.consoleOnTop(false)
hs.closeConsole()
hs.hotkey.setLogLevel("warning") -- no "Enabled hotkey" lines on every rebind
hs.window.filter.setLogLevel("nothing")

local VERSION = "1.2"
local SETTINGS_KEY = "hermetic.v1"
local HYPER = { "ctrl", "alt", "cmd" }

-- Settings -----------------------------------------------------------------------------------
local DEFAULTS = {
  gap = 16,              -- px between windows and at screen edges
  animation = 0.075,     -- s, keyboard moves
  swapAnimation = 0.18,  -- s, drag-to-swap
  cornerRadius = 16,     -- px, macOS window corners (drag outline + preview)
  ghostScale = 0.5,      -- drag preview size
  fitMinWidths = true,   -- widen columns for windows that can't get as narrow as a column
  monitors = {},         -- screen name -> { cols, rows, gap }; unset values use the defaults below
  knownScreens = {},     -- screen name -> { w, h }: every monitor seen, so disconnected ones still show
  startAtLogin = true,
  menuBarIcon = true,
  dragSwap = { enabled = true, mods = { "ctrl", "alt", "cmd" } },
  -- ⌃⌥⌘N: open a new window of an app, or run a command in a new Terminal window.
  newWindow = { kind = "app", role = "terminal", bundleID = "com.apple.Terminal", appName = "Terminal", command = "", url = "" },
  keys = {},             -- action id -> { mods, key, enabled }
  -- Saved layouts (none built in: make them in the app with ⌃⌥⌘= or Saved Layouts). A layout has
  -- one shortcut and one or more variations, each for some displays ("all" = any display) with its
  -- own grid. Each item is one window slot: a grid area {c, r, w, h} (0-based) on the layout's grid.
  -- An app's windows fill its slots front window first; if it has fewer windows than slots,
  -- they share the area the slots cover.
  layouts = {},
}

local function copy(t)
  if type(t) ~= "table" then return t end
  local c = {}
  for k, v in pairs(t) do c[k] = copy(v) end
  return c
end

local CFG = copy(DEFAULTS)
do
  local saved = hs.settings.get(SETTINGS_KEY)
  if type(saved) == "table" then
    for k, v in pairs(saved) do CFG[k] = copy(v) end
  end
end
CFG.wideScreen, CFG.wideCols, CFG.otherCols = nil, nil, nil -- replaced by per-monitor grids
local function splitAll(list) -- older "other windows" areas -> one slot per grid cell
  local items = {}
  for _, it in ipairs(list or {}) do
    if it.kind == "all" then
      local a = it.area
      for r = a[2], a[2] + a[4] - 1 do
        for c = a[1], a[1] + a[3] - 1 do
          items[#items + 1] = { app = it.app, bundleID = it.bundleID, area = { c, r, 1, 1 } }
        end
      end
    else
      items[#items + 1] = { app = it.app, bundleID = it.bundleID, area = it.area }
    end
  end
  return items
end
do
  local merged, byName = {}, {}
  for i, L in ipairs(CFG.layouts or {}) do
    L.enabled = nil
    if not L.variants then -- older: one grid per layout
      L.variants = { { id = "V" .. (L.id or i), monitors = L.monitors or { L.monitor or "all" },
        cols = L.cols or 8, rows = L.rows or 2, items = splitAll(L.items) } }
      L.monitors, L.monitor, L.cols, L.rows, L.items = nil, nil, nil, nil, nil
    end
    local first = byName[L.name]
    if first then -- same name = variations of one layout
      for _, v in ipairs(L.variants) do first.variants[#first.variants + 1] = v end
    else
      byName[L.name] = L
      merged[#merged + 1] = L
    end
  end
  CFG.layouts = merged
end
local function save() hs.settings.set(SETTINGS_KEY, CFG) end

local function applyGlobals()
  hs.window.animationDuration = CFG.animation
  hs.dockIcon(false)
  hs.menuIcon(false)
  hs.autoLaunch(CFG.startAtLogin and true or false)
end
applyGlobals()

local HERMETIC_APP = "io.github.pjbacelar.hermetic"
-- Hermetic's own windows (settings, welcome tour) stay out of empty cells, layouts and minimizing.
local function isOwn(w)
  local app = w:application()
  return app ~= nil and app:bundleID() == HERMETIC_APP
end

-- How many times each shortcut ran since the engine started; the welcome tour watches these.
local USAGE = {}
local function used(id) USAGE[id] = (USAGE[id] or 0) + 1 end

-- Geometry -------------------------------------------------------------------------------------
local function gapFor(screen)
  local m = CFG.monitors[screen:name() or ""] or {}
  return m.gap or CFG.gap
end

-- The frame for fractional (fx, fy, fw, fh) of `screen`'s usable area, with gaps.
local function rectFor(u, screen)
  local s = screen:frame()
  local GAP = gapFor(screen)
  local fx, fy, fw, fh = u[1], u[2], u[3], u[4]
  local x1, x2 = s.x + s.w * fx, s.x + s.w * (fx + fw)
  local y1, y2 = s.y + s.h * fy, s.y + s.h * (fy + fh)
  local l = (fx <= 0.001) and GAP or GAP / 2
  local r = (fx + fw >= 0.999) and GAP or GAP / 2
  local t = (fy <= 0.001) and GAP or GAP / 2
  local b = (fy + fh >= 0.999) and GAP or GAP / 2
  return hs.geometry.rect(x1 + l, y1 + t, (x2 - x1) - l - r, (y2 - y1) - t - b)
end

-- Place a window at fractional (fx, fy, fw, fh) of `screen`'s usable area, with gaps.
local function place(win, u, screen, duration)
  screen = screen or win:screen()
  local rect = rectFor(u, screen)
  if win:isMinimized() then win:unminimize() end
  win:setFrame(rect, duration)
  return rect
end

-- Grid for a screen: its per-monitor settings, else 4 x 2.
local function gridFor(screen)
  local m = CFG.monitors[screen:name() or ""] or {}
  return m.cols or 4, m.rows or 2
end
local function colsFor(screen) return (gridFor(screen)) end

-- Layout cells are named like a spreadsheet on an 8-column grid: span("C1","F2") = C1:F2.
local function cell(name)
  return string.byte(name:sub(1, 1)) - string.byte("A"), tonumber(name:sub(2)) - 1
end
local function span(a, b)
  local c1, r1 = cell(a)
  local c2, r2 = cell(b or a)
  return { c1 / 8, r1 / 2, (c2 - c1 + 1) / 8, (r2 - r1 + 1) / 2 }
end

-- Fit minimum widths ---------------------------------------------------------------------------
-- Some windows can't get as narrow as a column. With CFG.fitMinWidths on, Hermetic learns each
-- window's minimum width (it asks for a size and looks at what macOS gave it), widens the columns
-- that window sits in just enough, and splits the rest of the screen evenly between the other
-- columns. Every window Hermetic placed on that grid then moves to the new column edges.
-- Example: 4 columns are 25% each; a window in column 3 needs 30%, so column 3 gets 30% and the
-- other three get 70% / 3 each. Columns are shared by every row of the grid.
local slots = {}     -- window id -> { screen, cols, rows, c, w, r, h, frame, token, pending }
local minWidth = {}  -- window id -> px: the narrowest frame macOS let it have
local lastEdges = {} -- "screen|cols|rows" -> column edges (fractions) used by the last reflow
local slotToken = 0

local function near(a, b, tol)
  return math.abs(a.x - b.x) <= tol and math.abs(a.y - b.y) <= tol
    and math.abs(a.w - b.w) <= tol and math.abs(a.h - b.h) <= tol
end
local function gridKey(name, cols, rows) return name .. "|" .. cols .. "|" .. rows end
local function uniformEdges(cols)
  local e = {}
  for i = 0, cols do e[i] = i / cols end
  return e
end

-- Column edges for `cols` columns where each requirement { c, w, px } (a window spanning columns
-- c..c+w-1 that needs a frame of px) is met. Columns that need more than an even share keep what
-- they need; the rest share what's left evenly. If that would leave the others thinner than half
-- an even column, the minimums can't all fit: everything scales down to the screen instead.
local function columnEdges(screen, cols, reqs)
  local sw, GAP = screen:frame().w, gapFor(screen)
  local need = {}
  for i = 1, cols do need[i] = 0 end
  for _, q in ipairs(reqs) do
    local l = (q.c == 0) and GAP or GAP / 2
    local r = (q.c + q.w >= cols) and GAP or GAP / 2
    local per = (q.px + l + r) / sw / q.w
    for i = q.c + 1, math.min(cols, q.c + q.w) do need[i] = math.max(need[i], per) end
  end
  local floor = 0.5 / cols
  local widths, fixed = nil, {}
  while true do
    local rest, free = 1, 0
    for i = 1, cols do if fixed[i] then rest = rest - need[i] else free = free + 1 end end
    if free == 0 then break end
    local share, changed = rest / free, false
    if share < floor then break end
    for i = 1, cols do
      if not fixed[i] and need[i] > share + 1e-6 then fixed[i], changed = true, true end
    end
    if not changed then
      widths = {}
      for i = 1, cols do widths[i] = fixed[i] and need[i] or share end
      break
    end
  end
  if not widths then -- the minimums are wider than the screen can give
    local total = 0
    widths = {}
    for i = 1, cols do widths[i] = math.max(need[i], floor); total = total + widths[i] end
    for i = 1, cols do widths[i] = widths[i] / total end
  end
  local e = { [0] = 0 }
  for i = 1, cols do e[i] = e[i - 1] + widths[i] end
  e[cols] = 1
  return e
end

local function slotUnit(sl, edges)
  return { edges[sl.c], sl.r / sl.rows, edges[sl.c + sl.w] - edges[sl.c], sl.h / sl.rows }
end

-- Which grid slot a frame sits in exactly (within a few px), given column edges; nil if none.
local function matchSlot(f, screen, edges, cols, rows)
  for c = 0, cols - 1 do
    for w = 1, cols - c do
      for r = 0, rows - 1 do
        for h = 1, rows - r do
          local sl = { c = c, w = w, r = r, h = h, rows = rows }
          if near(f, rectFor(slotUnit(sl, edges), screen), 6) then return c, w, r, h end
        end
      end
    end
  end
end

local reflow -- defined below; watchFit and reflow call each other

-- After placing, look at the size macOS actually gave the window: wider than asked means it has a
-- minimum width. Learn it (or forget it, if the window got narrower than we thought it could) and
-- reflow so the columns make room.
local function watchFit(win, rect, screen, duration)
  local id = win:id()
  local sl = slots[id]
  if not sl then return end
  slotToken = slotToken + 1
  local token = slotToken
  sl.token, sl.pending = token, true
  hs.timer.doAfter((duration or CFG.animation) + 0.15, function()
    local cur = slots[id]
    if not cur or cur.token ~= token then return end
    local f = win:frame()
    cur.pending, cur.frame, cur.token = nil, f, nil
    if not CFG.fitMinWidths then return end
    local old = minWidth[id]
    local changed = false
    if f.w > rect.w + 8 then
      if not old or math.abs(f.w - old) > 4 then minWidth[id], changed = f.w, true end
    elseif old and rect.w < old - 8 then
      minWidth[id], changed = nil, true
    end
    if changed then reflow(screen, cur.cols, cur.rows) end
  end)
end

-- Put every window Hermetic placed on this screen's cols x rows grid on the column edges that fit
-- the learned minimum widths. Windows that were moved by hand since are let go. Windows nobody
-- placed but that sit exactly on the grid are picked up, so they move along too.
-- `force`: a window, or a list of them, to place even if already where they should be.
reflow = function(screen, cols, rows, duration, force)
  local name = screen:name() or ""
  local key = gridKey(name, cols, rows)
  local members, seen, forced = {}, {}, {}
  local candidates = {}
  if force then
    for _, w in ipairs(type(force) == "table" and force or { force }) do
      forced[w:id()] = true; candidates[#candidates + 1] = w
    end
  end
  -- the default window filter keeps a live list: ~1 ms, where visibleWindows() takes ~60 ms
  for _, w in ipairs(hs.window.filter.default:getWindows()) do candidates[#candidates + 1] = w end
  for _, win in ipairs(candidates) do
    local id = win:id()
    if id and not seen[id] and win:isStandard() then
      seen[id] = true
      local sl = slots[id]
      local f = win:frame()
      if sl and sl.screen == name and sl.cols == cols and sl.rows == rows then
        if forced[id] or sl.pending or not sl.frame or near(f, sl.frame, 12) then
          members[#members + 1] = win
        else
          slots[id] = nil -- moved by hand: no longer on the grid
        end
      elseif not sl and win:screen() == screen and CFG.fitMinWidths and not isOwn(win) then
        local c, w, r, h = matchSlot(f, screen, lastEdges[key] or uniformEdges(cols), cols, rows)
        if not c and lastEdges[key] then c, w, r, h = matchSlot(f, screen, uniformEdges(cols), cols, rows) end
        if c then
          slots[id] = { screen = name, cols = cols, rows = rows, c = c, w = w, r = r, h = h, frame = f }
          members[#members + 1] = win
        end
      end
    end
  end
  local reqs = {}
  if CFG.fitMinWidths then
    for _, win in ipairs(members) do
      local px, sl = minWidth[win:id()], slots[win:id()]
      if px then reqs[#reqs + 1] = { c = sl.c, w = sl.w, px = px } end
    end
  end
  local edges = (#reqs > 0) and columnEdges(screen, cols, reqs) or uniformEdges(cols)
  lastEdges[key] = edges
  for _, win in ipairs(members) do
    local u = slotUnit(slots[win:id()], edges)
    local rect = rectFor(u, screen)
    local sl = slots[win:id()]
    if forced[win:id()] or not near(win:frame(), rect, 2) then
      place(win, u, screen, duration)
      if CFG.fitMinWidths then watchFit(win, rect, screen, duration) else sl.frame, sl.pending = rect, nil end
    elseif not sl.token then -- already in place (and not waiting on a watch): settled
      sl.frame, sl.pending = win:frame(), nil
    end
  end
end

-- Coalesce reflows (a layout minimizing ten windows shouldn't reflow ten times).
local reflowTimers = {}
local function reflowSoon(name, cols, rows)
  local key = gridKey(name, cols, rows)
  if reflowTimers[key] then reflowTimers[key]:stop() end
  reflowTimers[key] = hs.timer.doAfter(0.2, function()
    reflowTimers[key] = nil
    for _, sc in ipairs(hs.screen.allScreens()) do
      if sc:name() == name then return reflow(sc, cols, rows) end
    end
  end)
end

-- Every grid that has windows on it, e.g. after the setting is switched.
local function reflowAll()
  local done = {}
  for _, sl in pairs(slots) do
    local key = gridKey(sl.screen, sl.cols, sl.rows)
    if not done[key] then done[key] = true; reflowSoon(sl.screen, sl.cols, sl.rows) end
  end
end

-- Remember that `win` sits at columns c..c+w-1, rows r..r+h-1 of a cols x rows grid on `screen`.
local function setSlot(win, screen, cols, rows, c, w, r, h)
  local id = win:id()
  local old = slots[id]
  slots[id] = { screen = screen:name() or "", cols = cols, rows = rows, c = c, w = w, r = r, h = h }
  -- leaving another grid: its columns may not need to be wide any more
  if old and minWidth[id] and gridKey(old.screen, old.cols, old.rows) ~= gridKey(slots[id].screen, cols, rows) then
    reflowSoon(old.screen, old.cols, old.rows)
  end
end

-- Place one window on a grid slot; with fitting on, the rest of the grid adjusts around it.
local function placeGrid(win, screen, cols, rows, c, w, r, h, duration)
  setSlot(win, screen, cols, rows, c, w, r, h)
  reflow(screen, cols, rows, duration, win)
end

-- Where a window sits on its screen's grid: column, width (columns), row, height (rows).
-- The slot Hermetic put it in, if it's still there (columns may be uneven); else the nearest
-- even-grid position.
local function gridPos(win, cols, rows)
  local sl = slots[win:id()]
  if sl and sl.cols == cols and sl.rows == rows and sl.screen == (win:screen():name() or "")
    and (sl.pending or (sl.frame and near(win:frame(), sl.frame, 12))) then
    return sl.c, sl.w, sl.r, sl.h
  end
  local s, f = win:screen():frame(), win:frame()
  local cw, ch = s.w / cols, s.h / rows
  local width = math.max(1, math.min(cols, math.floor(f.w / cw + 0.5)))
  local col = math.max(0, math.min(cols - width, math.floor((f.x - s.x) / cw + 0.5)))
  local height = math.max(1, math.min(rows, math.floor(f.h / ch + 0.5)))
  local row = math.max(0, math.min(rows - height, math.floor((f.y - s.y) / ch + 0.5)))
  return col, width, row, height
end

-- Move by dCol columns and/or change width by dWidth columns. Past the edge a window that is
-- shorter than the screen moves to the next (or previous) row; a full-height one wraps.
local function gridMove(dCol, dWidth)
  return function()
    local win = hs.window.focusedWindow()
    if not win then return end
    local cols, rows = gridFor(win:screen())
    local col, width, row, height = gridPos(win, cols, rows)
    width = math.max(1, math.min(cols, width + (dWidth or 0)))
    col = math.min(col, cols - width)
    if dCol ~= 0 then
      local last = cols - width
      col = col + dCol
      if col > last or col < 0 then
        col = (col > last) and 0 or last
        if height < rows then row = (row + dCol) % (rows - height + 1) end
      end
    end
    placeGrid(win, win:screen(), cols, rows, col, width, row, height)
  end
end

-- Height: shorter than the screen grows to full height; full height shrinks to the top row (up)
-- or the bottom row (down).
local function gridHeight(dir)
  return function()
    local win = hs.window.focusedWindow()
    if not win then return end
    local cols, rows = gridFor(win:screen())
    local col, width, row, height = gridPos(win, cols, rows)
    if height < rows then row, height = 0, rows else row, height = (dir < 0) and 0 or rows - 1, 1 end
    placeGrid(win, win:screen(), cols, rows, col, width, row, height)
  end
end

-- Centre width cycle: starts at half the columns, centred and full height. Each press adds a
-- column on each side until full width, then removes one per side down to a quarter, then grows
-- again. A window that was moved or resized in between starts over at half.
local centreCycle = {} -- window id -> { width = n, dir = 1 or -1 }
local function centerHalf()
  local win = hs.window.focusedWindow()
  if not win then return end
  local cols, rows = gridFor(win:screen())
  local parity = cols % 2 -- widths keep the parity of the grid so the window stays centred
  local function fit(w) -- nearest width >= w with the grid's parity
    w = math.max(1, math.ceil(w))
    if w % 2 ~= parity then w = w + 1 end
    return math.min(cols, w)
  end
  local half, minW = fit(cols / 2), fit(cols / 4)
  local col, width, row, height = gridPos(win, cols, rows)
  local st = centreCycle[win:id()]
  local onCycle = st and width == st.width and height == rows and col == (cols - width) / 2
  if not onCycle then
    st = { width = half, dir = 1 }
  else
    if width >= cols then st.dir = -1 elseif width <= minW then st.dir = 1 end
    st.width = math.max(minW, math.min(cols, width + 2 * st.dir))
    if st.width == width then st.width = fit(width + 2) end -- tiny grids: always move
  end
  centreCycle[win:id()] = st
  placeGrid(win, win:screen(), cols, rows, (cols - st.width) // 2, st.width, 0, rows)
end


-- Apps and layouts -------------------------------------------------------------------------------
local SLACK, CHROME, TERMINAL = "com.tinyspeck.slackmacgap", "com.google.Chrome", "com.apple.Terminal"

local function windowsOf(bundleID)
  local app = hs.application.get(bundleID)
  if not app then return {} end
  local ws = hs.fnutils.filter(app:allWindows(), function(w) return w:isStandard() end)
  table.sort(ws, function(a, b) return a:id() < b:id() end)
  return ws
end

local function appWindow(bundleID)
  local app = hs.application.get(bundleID)
  if not app then return nil end
  local w = app:mainWindow()
  if w and w:isStandard() then return w end
  return windowsOf(bundleID)[1]
end

local function activeScreen()
  local fw = hs.window.focusedWindow()
  return fw and fw:screen() or hs.screen.mainScreen()
end

-- Fit `wins` into an area (fractions of the screen). Up to one per column on a single row;
-- more than that splits into two rows (top row gets the extra one). Each row is split evenly.
local function tileArea(wins, area, scr, maxPerRow, rowsAllowed)
  local n = #wins
  if n == 0 then return end
  local x, y, w, h = area[1], area[2], area[3], area[4]
  local rows = (n > maxPerRow and rowsAllowed > 1) and 2 or 1
  local top = math.ceil(n / rows)
  local i = 0
  for r = 1, rows do
    local count = (r == 1) and top or (n - top)
    for c = 1, count do
      i = i + 1
      place(wins[i], { x + w * (c - 1) / count, y + h * (r - 1) / rows, w / count, h / rows }, scr)
    end
  end
end

local function minimizeOthers(keep, scr)
  local ids = {}
  for _, w in ipairs(keep) do if w then ids[w:id()] = true end end
  for _, w in ipairs(hs.window.visibleWindows()) do
    if w:isStandard() and not ids[w:id()] and w:screen() == scr and not isOwn(w) then w:minimize() end
  end
end

local function screenNamed(name)
  for _, sc in ipairs(hs.screen.allScreens()) do if sc:name() == name then return sc end end
end

-- Apply a saved layout on its monitor (or the active screen if that monitor isn't connected).
-- Only arranges windows that are already open; never opens new ones.
-- Which variation to use, and on which screen: the one made for the active screen, else an
-- "All Displays" one, else one whose monitor is connected (on that monitor).
local function pickVariant(L)
  local act = activeScreen()
  local name = act:name()
  for _, v in ipairs(L.variants) do
    for _, m in ipairs(v.monitors) do if m == name then return v, act end end
  end
  for _, v in ipairs(L.variants) do
    for _, m in ipairs(v.monitors) do if m == "all" then return v, act end end
  end
  for _, v in ipairs(L.variants) do
    for _, m in ipairs(v.monitors) do local sc = screenNamed(m); if sc then return v, sc end end
  end
  return L.variants[1], act
end
local function applyLayout(L)
  local V, scr = pickVariant(L)
  if not V then return end
  local cols, rows = V.cols, V.rows
  local function unit(a) return { a[1] / cols, a[2] / rows, a[3] / cols, a[4] / rows } end
  -- group slots by app, keeping their order
  local order, slots = {}, {}
  for _, it in ipairs(V.items) do
    if not slots[it.bundleID] then slots[it.bundleID] = {}; order[#order + 1] = it.bundleID end
    table.insert(slots[it.bundleID], it.area)
  end
  local keep, gridded = {}, {}
  for _, bid in ipairs(order) do
    local s = slots[bid]
    local wins = windowsOf(bid)
    local front = appWindow(bid)
    if front then -- front window takes the first slot
      wins = hs.fnutils.filter(wins, function(w) return w:id() ~= front:id() end)
      table.insert(wins, 1, front)
    end
    if #wins >= #s then
      for i, a in ipairs(s) do
        setSlot(wins[i], scr, cols, rows, a[1], a[3], a[2], a[4])
        keep[#keep + 1] = wins[i]
        gridded[#gridded + 1] = wins[i]
      end
    elseif #wins > 0 then -- fewer windows than slots: share the area the slots cover
      local c1, r1, c2, r2 = math.huge, math.huge, 0, 0
      for _, a in ipairs(s) do
        c1, r1 = math.min(c1, a[1]), math.min(r1, a[2])
        c2, r2 = math.max(c2, a[1] + a[3]), math.max(r2, a[2] + a[4])
      end
      tileArea(wins, unit({ c1, r1, c2 - c1, r2 - r1 }), scr, c2 - c1, r2 - r1)
      for _, w in ipairs(wins) do keep[#keep + 1] = w; slots[w:id()] = nil end -- off the grid
    end
  end
  if #gridded > 0 then reflow(scr, cols, rows, nil, gridded) end -- one pass, columns fitted
  if L.minimizeOthers then minimizeOthers(keep, scr) end
end

-- Snapshot the windows on `scr` as layout items, snapped to its grid. Doesn't save anything.
local function captureItems(scr)
  local cols, rows = gridFor(scr)
  local s = scr:frame()
  local byApp, order = {}, {}
  for _, w in ipairs(hs.window.orderedWindows()) do -- front to back
    if w:isStandard() and w:screen() == scr and not isOwn(w) then
      local f = w:frame()
      local c1 = math.max(0, math.min(cols - 1, math.floor((f.x - s.x) / s.w * cols + 0.5)))
      local r1 = math.max(0, math.min(rows - 1, math.floor((f.y - s.y) / s.h * rows + 0.5)))
      local c2 = math.max(c1 + 1, math.min(cols, math.floor((f.x2 - s.x) / s.w * cols + 0.5)))
      local r2 = math.max(r1 + 1, math.min(rows, math.floor((f.y2 - s.y) / s.h * rows + 0.5)))
      local app = w:application()
      local bid = app and app:bundleID()
      if bid then
        if not byApp[bid] then byApp[bid] = { name = app:name(), boxes = {} }; order[#order + 1] = bid end
        table.insert(byApp[bid].boxes, { c1, r1, c2, r2 })
      end
    end
  end
  local items = {}
  for _, bid in ipairs(order) do
    for _, x in ipairs(byApp[bid].boxes) do
      items[#items + 1] = { app = byApp[bid].name, bundleID = bid, area = { x[1], x[2], x[3] - x[1], x[4] - x[2] } }
    end
  end
  if #items == 0 then return nil end
  return { items = items, cols = cols, rows = rows, source = scr:name() }
end

-- Next free ⌃⌥⌘ + digit (1..9, then 0) for a new layout.
local function nextLayoutKey()
  local taken = {}
  for _, L in ipairs(CFG.layouts) do
    if L.key ~= "" and table.concat(L.mods or {}, "+") == "ctrl+alt+cmd" then taken[L.key] = true end
  end
  for _, k in ipairs({ "1", "2", "3", "4", "5", "6", "7", "8", "9", "0" }) do
    if not taken[k] then return k end
  end
  return ""
end

-- New Terminal in the first empty cell: external monitors first, left to right, top row first.
-- A cell is empty when no visible window covers more than 15% of it. When all are taken it
-- cycles through the cells, external monitor first.
local overflowIdx = 0
local function screensByPreference()
  local ext, builtin = {}, {}
  for _, sc in ipairs(hs.screen.allScreens()) do
    if (sc:name() or ""):find("Built%-in") then builtin[#builtin + 1] = sc else ext[#ext + 1] = sc end
  end
  table.sort(ext, function(a, b) return a:frame().x < b:frame().x end)
  for _, sc in ipairs(builtin) do ext[#ext + 1] = sc end
  return ext
end

local function firstEmptyCell()
  local frames = {}
  for _, w in ipairs(hs.window.visibleWindows()) do
    if w:isStandard() and not isOwn(w) then frames[#frames + 1] = w:frame() end
  end
  local all = {}
  for _, sc in ipairs(screensByPreference()) do
    local s = sc:frame()
    local cols, rows = gridFor(sc)
    for r = 0, rows - 1 do
      for c = 0, cols - 1 do
        local u = { c / cols, r / rows, 1 / cols, 1 / rows }
        all[#all + 1] = { sc = sc, u = u, c = c, r = r, cols = cols, rows = rows }
        local rect = hs.geometry.rect(s.x + s.w * u[1], s.y + s.h * u[2], s.w * u[3], s.h * u[4])
        local free = true
        for _, f in ipairs(frames) do
          local i = rect:intersect(f)
          if i.w > 0 and i.h > 0 and i.w * i.h > 0.15 * rect.w * rect.h then free = false; break end
        end
        if free then return all[#all] end
      end
    end
  end
  overflowIdx = overflowIdx % #all + 1
  return all[overflowIdx]
end

-- Opening a new window ---------------------------------------------------------------------------
-- ⌃⌥⌘N opens one of four things (settings > newWindow, picked in the welcome tour or Windows):
--   role "browser"  a browser window, optionally at `url`
--   role "note"     a new note in the chosen notes app
--   role "email"    a new message in the chosen mail app
--   role "terminal" a terminal window, optionally running `command` (kind = "command")
-- Older settings without a role still work: kind "app" is ⌘N in that app, kind "command" runs in Terminal.
local ITERM = "com.googlecode.iterm2"
local SAFARI = "com.apple.Safari"
-- Browsers that take --new-window <url> on the command line (Chromium family and Firefox).
local NEW_WINDOW_ARG = { [CHROME] = true, ["com.brave.Browser"] = true, ["com.microsoft.edgemac"] = true,
  ["com.vivaldi.Vivaldi"] = true, ["org.mozilla.firefox"] = true, ["company.thebrowser.Browser"] = true,
  ["com.operasoftware.Opera"] = true }

local function asString(v) return '"' .. tostring(v):gsub("\\", "\\\\"):gsub('"', '\\"') .. '"' end
local function normalizeURL(u)
  u = (u or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if u ~= "" and not u:find("^%a[%w+.-]*:") then u = "https://" .. u end
  return u
end

-- Open a new window of `bundleID` and call onWindow(win) once it exists. `opts` is the command to run
-- (a string, for Terminal) or { command = ..., url = ... }. Apps that add to their front window
-- instead of opening one (Notes' ⌘N) get that window placed.
local function spawnWindow(bundleID, opts, onWindow)
  if type(opts) ~= "table" then opts = { command = opts } end
  local cmd = opts.command or ""
  local url = normalizeURL(opts.url)
  local before = {}
  local typeAfter = nil -- a command to type into the new window (terminals we can't script)
  local tries = 0
  local function remember() for _, w in ipairs(windowsOf(bundleID)) do before[w:id()] = true end end
  local function settle()
    tries = tries + 1
    local new = nil
    for _, w in ipairs(windowsOf(bundleID)) do
      if not before[w:id()] then new = w end -- newest wins
    end
    if not new then
      if tries < 20 then return hs.timer.doAfter(0.1, settle) end
      new = appWindow(bundleID)
      if not new then return end
    end
    onWindow(new)
    if typeAfter then
      hs.timer.doAfter(0.4, function()
        new:focus()
        hs.eventtap.keyStrokes(typeAfter)
        hs.eventtap.keyStroke({}, "return")
      end)
    end
  end
  local function open(app)
    remember()
    if bundleID == TERMINAL then
      hs.osascript.applescript('tell application "Terminal"\n do script ' .. asString(cmd) .. '\n activate\n end tell')
    elseif bundleID == ITERM then
      hs.osascript.applescript('tell application "iTerm"\n activate\n set w to (create window with default profile)\n'
        .. (cmd ~= "" and ('tell current session of w to write text ' .. asString(cmd) .. '\n') or "") .. 'end tell')
    elseif url ~= "" and bundleID == SAFARI then
      hs.osascript.applescript('tell application "Safari"\n make new document with properties {URL:' .. asString(url) .. '}\n activate\n end tell')
    elseif url ~= "" and NEW_WINDOW_ARG[bundleID] then
      hs.task.new("/usr/bin/open", nil, { "-nb", bundleID, "--args", "--new-window", url }):start()
    else
      app = app or hs.application.get(bundleID)
      app:activate()
      hs.eventtap.keyStroke({ "cmd" }, "n", 0, app)
      if cmd ~= "" then typeAfter = cmd end
      if url ~= "" then -- a browser we can't script: new window, then type the address
        typeAfter = url
      end
    end
    hs.timer.doAfter(0.1, settle)
  end
  local scripted = bundleID == TERMINAL or bundleID == ITERM or (url ~= "" and (bundleID == SAFARI or NEW_WINDOW_ARG[bundleID]))
  local app = hs.application.get(bundleID)
  if app or scripted then return open(app) end
  -- not running: launch, wait for it to be ready, then ⌘N (so Mail opens a message, not just its viewer)
  hs.application.launchOrFocusByBundleID(bundleID)
  local waited = 0
  local function ready()
    waited = waited + 1
    local a = hs.application.get(bundleID)
    if a and (a:mainWindow() or waited > 30) then return hs.timer.doAfter(0.4, function() open(a) end) end
    if waited < 60 then hs.timer.doAfter(0.1, ready) end
  end
  hs.timer.doAfter(0.2, ready)
end

-- New window in the first empty cell (see "Opening a new window" above for what it opens).
local function newWindowInEmptyCell()
  local nw = CFG.newWindow or DEFAULTS.newWindow
  local isCommand = nw.kind == "command" and (nw.command or "") ~= ""
  local bundleID = nw.bundleID ~= "" and nw.bundleID or TERMINAL
  -- a command only goes to an app chosen as a terminal (older settings kept another app's id here)
  if nw.kind == "command" and nw.role ~= "terminal" then bundleID = TERMINAL end
  local target = firstEmptyCell()
  spawnWindow(bundleID, { command = isCommand and nw.command or "", url = nw.role == "browser" and nw.url or "" }, function(new)
    placeGrid(new, target.sc, target.cols, target.rows, target.c, 1, target.r, 1)
    new:focus()
  end)
end

-- Actions (what the settings window lists) -------------------------------------------------------
local openUI -- defined below
local recordWindow -- defined below
local screenshotWindow -- defined below
local openSaveLayout -- defined below
local ACTIONS = {
  { id = "heightUp",    group = "Move and resize", name = "Taller / top row",     key = "up",
    desc = "One row grows to both rows. From both rows, keeps the top row.", fn = gridHeight(-1) },
  { id = "heightDown",  group = "Move and resize", name = "Taller / bottom row",  key = "down",
    desc = "One row grows to both rows. From both rows, keeps the bottom row.", fn = gridHeight(1) },
  { id = "moveLeft",    group = "Move and resize", name = "Move left",            key = "left",
    desc = "One column left. Past the edge, a half-height window moves up a row.", fn = gridMove(-1) },
  { id = "moveRight",   group = "Move and resize", name = "Move right",           key = "right",
    desc = "One column right. Past the edge, a half-height window drops a row.", fn = gridMove(1) },
  { id = "wider",       group = "Move and resize", name = "Wider",                key = ".",
    desc = "One column wider, keeping the left edge.", fn = gridMove(0, 1) },
  { id = "narrower",    group = "Move and resize", name = "Narrower",             key = ",",
    desc = "One column narrower, keeping the left edge.", fn = gridMove(0, -1) },
  { id = "centerHalf",  group = "Move and resize", name = "Centre, cycle width", key = "space",
    desc = "Centred, full height. Starts at half, each press adds a column per side up to full, then shrinks to a quarter and back.", fn = centerHalf },
  { id = "newTerminal", group = "Windows",         name = "New Window",           key = "n",
    desc = "Opens a new window in the first empty cell, external monitor first.", fn = newWindowInEmptyCell },
  { id = "saveLayout",  group = "Layouts",         name = "Save as layout",       key = "=",
    desc = "Saves the windows on this screen as a new layout. Name it, pick displays and a shortcut.",
    fn = function() openSaveLayout() end },
  { id = "recordWindow", group = "Windows",       name = "Record a window",      key = "r",
    desc = "Hover to outline a window, click to record just it. Press again to stop; opens in QuickTime.",
    fn = function() recordWindow() end },
  { id = "screenshotWindow", group = "Windows",   name = "Screenshot a window",  key = "s",
    desc = "Hover to outline a window, click to save a picture of just it. Also copied to the clipboard.",
    fn = function() screenshotWindow() end },
}

local function keyFor(a)
  local k = CFG.keys[a.id] or {}
  return {
    mods = k.mods or HYPER,
    key = (k.key ~= nil) and k.key or a.key,
    enabled = (k.enabled == nil) and true or k.enabled,
  }
end

local bound = {}
local function unbindAll()
  for _, h in ipairs(bound) do h:delete() end
  bound = {}
end
local function bindAll()
  unbindAll()
  for _, a in ipairs(ACTIONS) do
    local k = keyFor(a)
    if k.enabled and k.key and k.key ~= "" then
      local ok, hk = pcall(hs.hotkey.bind, k.mods, k.key, function() used(a.id); a.fn() end)
      if ok and hk then bound[#bound + 1] = hk end
    end
  end
  for _, L in ipairs(CFG.layouts) do
    if L.key and L.key ~= "" then
      local ok, hk = pcall(hs.hotkey.bind, L.mods, L.key, function() used("layout"); applyLayout(L) end)
      if ok and hk then bound[#bound + 1] = hk end
    end
  end
end

-- Drag to swap ----------------------------------------------------------------------------------
-- Hold the modifiers and drag anywhere in a window. A scaled screenshot of it follows the mouse
-- (the real window is parked off-screen meanwhile); the window under the pointer gets a white
-- outline. Let go over it and the two swap position and size, animated.
local drag = nil

local function snapshot(skipID)
  local list = {}
  for _, w in ipairs(hs.window.orderedWindows()) do
    if w:id() ~= skipID and w:isStandard() then list[#list + 1] = { win = w, frame = w:frame() } end
  end
  return list
end
local function hit(list, pt)
  for _, it in ipairs(list) do if pt:inside(it.frame) then return it end end
end

-- White outline hugging a window's outer edge, following its rounded corners.
-- `holder.outline` keeps the canvas between calls.
local function outlineIn(holder, frame)
  local sw, R = 3, CFG.cornerRadius
  local f = { x = frame.x - sw, y = frame.y - sw, w = frame.w + 2 * sw, h = frame.h + 2 * sw }
  if not holder.outline then holder.outline = hs.canvas.new(f):level(hs.canvas.windowLevels.overlay) end
  holder.outline:frame(f)
  holder.outline[1] = { type = "rectangle", action = "strokeAndFill", strokeWidth = sw,
    frame = { x = sw / 2, y = sw / 2, w = f.w - sw, h = f.h - sw },
    strokeColor = { white = 1, alpha = 0.95 }, fillColor = { white = 1, alpha = 0.10 },
    roundedRectRadii = { xRadius = R + sw / 2, yRadius = R + sw / 2 } }
  holder.outline:show()
end
local function outline(frame) outlineIn(drag, frame) end

local function tween(cv, from, to, dur, done)
  if dur <= 0 then cv:frame(to); if done then done() end; return nil end
  local t0 = hs.timer.secondsSinceEpoch()
  local timer
  timer = hs.timer.doEvery(1 / 60, function()
    local k = math.min(1, (hs.timer.secondsSinceEpoch() - t0) / dur)
    local e = 1 - (1 - k) ^ 3
    cv:frame({ x = from.x + (to.x - from.x) * e, y = from.y + (to.y - from.y) * e,
      w = from.w + (to.w - from.w) * e, h = from.h + (to.h - from.h) * e })
    if k >= 1 then timer:stop(); if done then done() end end
  end)
  return timer
end

local function makeGhost(win, frame)
  local cv = hs.canvas.new(frame):level(hs.canvas.windowLevels.overlay + 1)
  local R = CFG.cornerRadius * CFG.ghostScale
  local img = hs.screenRecordingState() and win:snapshot()
  if img then
    local sz, trim = img:size(), 3
    img = img:croppedCopy({ x = trim, y = trim, w = sz.w - 2 * trim, h = sz.h - 2 * trim }) or img
    cv[1] = { type = "rectangle", action = "clip", roundedRectRadii = { xRadius = R, yRadius = R } }
    cv[2] = { type = "image", image = img, imageScaling = "scaleToFit", imageAlpha = 0.9 }
    cv[3] = { type = "resetClip" }
  else
    local app = win:application()
    cv[1] = { type = "rectangle", action = "fill", fillColor = { white = 0.15, alpha = 0.85 },
      roundedRectRadii = { xRadius = R, yRadius = R } }
    if app and app:bundleID() then
      cv[2] = { type = "image", image = hs.image.imageFromAppBundle(app:bundleID()),
        frame = { x = "35%", y = "20%", w = "30%", h = "40%" } }
    end
    cv[#cv + 1] = { type = "text", text = win:title() or "", textAlignment = "center", textSize = 18,
      textColor = { white = 1 }, frame = { x = "5%", y = "65%", w = "90%", h = "30%" } }
  end
  cv:show()
  return cv
end

local function ghostFrame(pt)
  local k = CFG.ghostScale
  return { x = pt.x - drag.offset.x * k, y = pt.y - drag.offset.y * k, w = drag.origin.w * k, h = drag.origin.h * k }
end

local T = hs.eventtap.event.types
SwapTap = hs.eventtap.new({ T.leftMouseDown, T.leftMouseDragged, T.leftMouseUp }, function(e)
  local t = e:getType()
  local pt = hs.geometry.point(e:location())
  if t == T.leftMouseDown then
    if not e:getFlags():containExactly(CFG.dragSwap.mods) then return false end
    local top = hit(snapshot(), pt)
    if not top then return false end
    local f = top.frame
    drag = { win = top.win, origin = f, offset = { x = pt.x - f.x, y = pt.y - f.y },
      others = snapshot(top.win:id()) }
    drag.ghost = makeGhost(top.win, f)
    drag.shrink = tween(drag.ghost, f, ghostFrame(pt), CFG.swapAnimation)
    local maxX = 0
    for _, sc in ipairs(hs.screen.allScreens()) do maxX = math.max(maxX, sc:fullFrame().x2) end
    top.win:setTopLeft({ x = maxX + 50, y = f.y }, 0)
    return true
  end
  if not drag then return false end
  if t == T.leftMouseDragged then
    if drag.shrink then drag.shrink:stop(); drag.shrink = nil end
    drag.ghost:frame(ghostFrame(pt))
    local tgt = hit(drag.others, pt)
    if tgt ~= drag.target then
      drag.target = tgt
      if tgt then outline(tgt.frame) elseif drag.outline then drag.outline:hide() end
    end
    return true
  end
  local d = drag
  drag = nil
  if d.shrink then d.shrink:stop() end
  if d.outline then d.outline:delete() end
  local tgt = hit(d.others, pt)
  local ghost = d.ghost
  local dest = tgt and tgt.frame or d.origin
  if tgt then tgt.win:setFrame(d.origin, CFG.swapAnimation) end
  local a, b = d.win:id(), tgt and tgt.win:id()
  if b then -- the two swap grid slots too
    slots[a], slots[b] = slots[b], slots[a]
    for _, id in ipairs({ a, b }) do local sl = slots[id]; if sl then sl.frame, sl.pending = nil, true end end
  end
  if tgt then used("dragSwap") end
  tween(ghost, ghost:frame(), dest, CFG.swapAnimation, function()
    d.win:setFrame(dest, 0)
    hs.timer.doAfter(0.03, function() ghost:delete() end)
    if b then -- settle the slots; a wide window may have landed in a narrow column
      for _, id in ipairs({ a, b }) do local sl = slots[id]; if sl then reflowSoon(sl.screen, sl.cols, sl.rows) end end
    end
  end)
  return true
end)

local function applyDragSwap()
  if CFG.dragSwap.enabled and #CFG.dragSwap.mods > 0 then SwapTap:start() else SwapTap:stop() end
end

-- Record a window: ⌃⌥⌘R, hover to outline a window, click to start recording just that window
-- (screencapture -v -l<id>, follows the window, nothing else on screen). ⌃⌥⌘R again or a click
-- on the red badge stops it; the movie opens in QuickTime Player. Esc cancels picking.
local pick, rec = nil, nil
local REC_DIR = os.getenv("HOME") .. "/Movies/Hermetic"

local function badgeFrame(f) return { x = f.x + f.w - 118, y = f.y + 10, w = 104, h = 28 } end

local stopRecording
local function startRecording(win)
  hs.fs.mkdir(REC_DIR)
  local file = REC_DIR .. "/Recording " .. os.date("%Y-%m-%d at %H.%M.%S") .. ".mov"
  local badge = hs.canvas.new(badgeFrame(win:frame())):level(hs.canvas.windowLevels.overlay + 2)
  badge[1] = { type = "rectangle", action = "fill", fillColor = { red = 0.85, green = 0.15, blue = 0.15, alpha = 0.92 },
    roundedRectRadii = { xRadius = 14, yRadius = 14 } }
  badge[2] = { type = "circle", action = "fill", fillColor = { white = 1 }, center = { x = 16, y = 14 }, radius = 5 }
  badge[3] = { type = "text", text = "0:00  Stop", textSize = 13, textColor = { white = 1 },
    frame = { x = 28, y = 5, w = 74, h = 20 } }
  badge:canvasMouseEvents(true, false, false, false)
  badge:mouseCallback(function() stopRecording() end)
  badge:show()
  local task = hs.task.new("/usr/sbin/screencapture", function(code)
    if code == 0 and hs.fs.attributes(file) then hs.execute('open -a "QuickTime Player" ' .. string.format("%q", file)) end
  end, { "-x", "-v", "-l" .. win:id(), file })
  task:start()
  local t0 = os.time()
  rec = { task = task, badge = badge, win = win, file = file }
  rec.timer = hs.timer.doEvery(0.5, function()
    if not rec then return end
    local secs = os.time() - t0
    badge[3].text = string.format("%d:%02d  Stop", secs // 60, secs % 60)
    local ok, f = pcall(function() return rec.win:frame() end)
    if ok and f then badge:frame(badgeFrame(f)) end
  end)
end

stopRecording = function()
  if not rec then return end
  local r = rec
  rec = nil
  r.timer:stop()
  r.badge:delete()
  if r.task:isRunning() then r.task:interrupt() end
end

local function endPick()
  if not pick then return end
  pick.tap:stop()
  if pick.outline then pick.outline:delete() end
  if pick.tip then pick.tip:delete() end
  pick = nil
end

-- Hover to outline a window, click to pick it. `label` is the tip text, `dot` the tip icon colour.
local function pickWindow(label, dot, onPick)
  if pick then return endPick() end
  pick = { list = snapshot() }
  local m = hs.mouse.absolutePosition()
  pick.tip = hs.canvas.new({ x = m.x + 18, y = m.y + 18, w = 318, h = 36 }):level(hs.canvas.windowLevels.overlay + 2)
  pick.tip[1] = { type = "rectangle", action = "fill", fillColor = { white = 0.04, alpha = 0.92 },
    roundedRectRadii = { xRadius = 18, yRadius = 18 }, withShadow = true }
  pick.tip[2] = { type = "circle", action = "stroke", strokeColor = { white = 1, alpha = 0.9 }, strokeWidth = 1.5,
    center = { x = 20, y = 18 }, radius = 8 }
  pick.tip[3] = { type = "circle", action = "fill", fillColor = dot,
    center = { x = 20, y = 18 }, radius = 5 }
  pick.tip[4] = { type = "text", text = hs.styledtext.new(label, {
      font = { name = ".AppleSystemUIFontBold", size = 14 }, color = { white = 1 } }) ..
    hs.styledtext.new("   Esc cancels", { font = { name = ".AppleSystemUIFont", size = 13 }, color = { white = 0.65 } }),
    frame = { x = 36, y = 8, w = 280, h = 22 } }
  pick.tip:show()
  local function hover(pt)
    local it = hit(pick.list, pt)
    pick.target = it
    if it then outlineIn(pick, it.frame) elseif pick.outline then pick.outline:hide() end
    pick.tip:topLeft({ x = pt.x + 18, y = pt.y + 18 })
  end
  pick.tap = hs.eventtap.new({ T.mouseMoved, T.leftMouseDown, T.leftMouseUp, T.keyDown }, function(e)
    local t = e:getType()
    if t == T.keyDown then
      if e:getKeyCode() == hs.keycodes.map.escape then endPick(); return true end
      return false
    end
    local pt = hs.geometry.point(e:location())
    if t == T.mouseMoved then hover(pt); return false end
    if t == T.leftMouseDown then
      local it = hit(pick.list, pt)
      endPick()
      if it then onPick(it.win) end
      return true
    end
    return true -- swallow the matching mouse-up
  end):start()
  hover(hs.geometry.point(m))
end

recordWindow = function()
  if rec then return stopRecording() end
  pickWindow("Click a window to record", { red = 0.94, green = 0.27, blue = 0.27 }, startRecording)
end

-- Screenshot a window: ⌃⌥⌘S, then click. Saved where macOS saves screenshots (Desktop unless
-- changed) and copied to the clipboard.
local function screenshotDir()
  local loc = hs.execute("defaults read com.apple.screencapture location 2>/dev/null"):gsub("%s+$", "")
  loc = loc:gsub("^~", os.getenv("HOME"))
  if loc ~= "" and hs.fs.attributes(loc, "mode") == "directory" then return loc end
  return os.getenv("HOME") .. "/Desktop"
end
screenshotWindow = function()
  pickWindow("Click a window to screenshot", { white = 1 }, function(win)
    local file = screenshotDir() .. "/Screenshot " .. os.date("%Y-%m-%d at %H.%M.%S") .. ".png"
    hs.task.new("/usr/sbin/screencapture", function(code)
      if code ~= 0 or not hs.fs.attributes(file) then return end
      local img = hs.image.imageFromPath(file)
      if img then hs.pasteboard.writeObjects(img) end
      local ok, f = pcall(function() return win:frame() end)
      if ok and f then
        local flash = {}
        outlineIn(flash, f)
        hs.timer.doAfter(0.35, function() flash.outline:delete() end)
      end
    end, { "-x", "-l" .. win:id(), file }):start()
  end)
end

-- Menu bar icon (optional) ---------------------------------------------------------------------
local menu = nil

-- Icons follow the app icon: the enclosing box is faint (21% alpha), the parts inside are solid.
-- Drawn in black as template images, so macOS tints them for light and dark menus.
local FAINT = { white = 0, alpha = 0.21 }
local K = { white = 0 }
local function box(c, i, x, y, w, h, r, lw)
  c[i] = { type = "rectangle", action = "stroke", strokeColor = FAINT, strokeWidth = lw,
    roundedRectRadii = { xRadius = r, yRadius = r }, frame = { x = x + lw / 2, y = y + lw / 2, w = w - lw, h = h - lw } }
end
local function pill(c, i, x, y, w, h, alpha)
  c[i] = { type = "rectangle", action = "fill", fillColor = { white = 0, alpha = alpha or 1 },
    roundedRectRadii = { xRadius = w / 2, yRadius = w / 2 }, frame = { x = x, y = y, w = w, h = h } }
end
-- The Hermetic mark (from icons/menubar-icon.svg, a 274 unit square) drawn at `size` points.
local function mark(c, size)
  local k = size / 274
  box(c, 1, 0, 0, 274 * k, 274 * k, 77 * k, 24 * k)
  pill(c, 2, 52 * k, 53 * k, 42 * k, 169 * k)
  pill(c, 3, 116 * k, 53 * k, 42 * k, 74 * k)
  pill(c, 4, 116 * k, 147 * k, 42 * k, 75 * k)
  pill(c, 5, 180 * k, 53 * k, 42 * k, 169 * k)
end
local function menuIcon()
  local c = hs.canvas.new({ x = 0, y = 0, w = 18, h = 18 })
  mark(c, 18)
  local img = c:imageFromCanvas()
  c:delete()
  return img
end

-- Small template icons for the menu (16 pt), same faint box + solid inside style.
local function glyph(draw)
  local c = hs.canvas.new({ x = 0, y = 0, w = 16, h = 16 })
  draw(c)
  local img = c:imageFromCanvas():template(true)
  c:delete()
  return img
end
local GLYPHS = {}
local function glyphs()
  if GLYPHS.open then return GLYPHS end
  GLYPHS.open = glyph(function(c) mark(c, 16) end)
  GLYPHS.record = glyph(function(c)
    c[1] = { type = "circle", action = "stroke", strokeColor = FAINT, strokeWidth = 1.5, center = { x = 8, y = 8 }, radius = 7.2 }
    c[2] = { type = "circle", action = "fill", fillColor = K, center = { x = 8, y = 8 }, radius = 3.6 }
  end)
  GLYPHS.shot = glyph(function(c) -- camera: solid body, lens cut out with a dot inside
    c[1] = { type = "rectangle", action = "fill", fillColor = K, roundedRectRadii = { xRadius = 1.2, yRadius = 1.2 },
      frame = { x = 5, y = 2, w = 6, h = 3 } }
    c[2] = { type = "rectangle", action = "fill", fillColor = K, roundedRectRadii = { xRadius = 3, yRadius = 3 },
      frame = { x = 1, y = 4, w = 14, h = 10.5 } }
    c[3] = { type = "circle", action = "fill", fillColor = K, compositeRule = "clear", center = { x = 8, y = 9.25 }, radius = 3.6 }
    c[4] = { type = "circle", action = "fill", fillColor = K, center = { x = 8, y = 9.25 }, radius = 2 }
  end)
  GLYPHS.save = glyph(function(c)
    box(c, 1, 0, 0, 16, 16, 4.5, 1.5)
    pill(c, 2, 7.1, 3.8, 1.8, 8.4)
    pill(c, 3, 3.8, 7.1, 8.4, 1.8)
    c[3].roundedRectRadii = { xRadius = 0.9, yRadius = 0.9 }
  end)
  GLYPHS.layout = glyph(function(c)
    box(c, 1, 0, 0, 16, 16, 4.5, 1.5)
    pill(c, 2, 3.4, 3.4, 3.6, 9.2)
    pill(c, 3, 9, 3.4, 3.6, 4)
    pill(c, 4, 9, 8.6, 3.6, 4)
  end)
  GLYPHS.warn = glyph(function(c) drawWarn(c, 16) end)
  GLYPHS.reload = hs.image.imageFromName("NSRefreshTemplate") or GLYPHS.open
  return GLYPHS
end

local KEYSYM = { up = "↑", down = "↓", left = "←", right = "→", space = "Space", ["return"] = "↩", tab = "⇥" }
local function shortcutText(mods, key)
  if not key or key == "" then return "" end
  local out = ""
  for _, m in ipairs({ "ctrl", "alt", "shift", "cmd" }) do
    if hs.fnutils.contains(mods or {}, m) then out = out .. ({ ctrl = "⌃", alt = "⌥", shift = "⇧", cmd = "⌘" })[m] end
  end
  return out .. (KEYSYM[key] or key:upper())
end

-- Menu title with the shortcut right-aligned and dimmed, like native menus.
local MENU_FONT = { name = ".AppleSystemUIFont", size = 14 }
local function menuTitle(text, mods, key)
  local para = { tabStops = { { location = 270, tabStopType = "right" } } }
  local t = hs.styledtext.new(text, { font = MENU_FONT, paragraphStyle = para })
  local sc = shortcutText(mods, key)
  if sc ~= "" then
    t = t .. hs.styledtext.new("\t" .. sc, { font = MENU_FONT, paragraphStyle = para,
      color = { list = "System", name = "tertiaryLabelColor" } })
  end
  return t
end

local function actionKey(id)
  local a = hs.fnutils.find(ACTIONS, function(x) return x.id == id end)
  if not a then return nil end
  local k = keyFor(a)
  if not k.enabled then return nil end
  return k.mods, k.key
end

local missingPerms -- defined below
local function menuItems()
  local G = glyphs()
  local miss = missingPerms and missingPerms() or {}
  local items = {}
  if #miss > 0 then
    items[#items + 1] = { title = menuTitle("Needs " .. table.concat(miss, " and ") .. " permission…"), image = G.warn, fn = function() openUI() end }
    items[#items + 1] = { title = "-" }
  end
  local base = {
    { title = menuTitle("Open Settings…"), image = G.open, fn = function() openUI() end },
    { title = "-" },
    { title = menuTitle("Record a window", actionKey("recordWindow")), image = G.record, fn = function() recordWindow() end },
    { title = menuTitle("Screenshot a window", actionKey("screenshotWindow")), image = G.shot, fn = function() screenshotWindow() end },
    { title = menuTitle("Save New Layout…", actionKey("saveLayout")), image = G.save, fn = function() openSaveLayout() end },
  }
  for _, it in ipairs(base) do items[#items + 1] = it end
  if #CFG.layouts > 0 then
    items[#items + 1] = { title = "-" }
    items[#items + 1] = { title = "Layouts", disabled = true }
    for _, L in ipairs(CFG.layouts) do
      items[#items + 1] = { title = menuTitle(L.name, L.mods, L.key), image = G.layout, fn = function() applyLayout(L) end }
    end
  end
  items[#items + 1] = { title = "-" }
  items[#items + 1] = { title = menuTitle("Reload"), image = G.reload, fn = hs.reload }
  items[#items + 1] = { title = menuTitle("Quit"), fn = function()
    local app = hs.application.get("io.github.pjbacelar.hermetic")
    if app then app:kill() end
    hs.timer.doAfter(0.1, function() hs.application.get("org.hammerspoon.Hammerspoon"):kill() end)
  end }
  return items
end

-- Warning triangle (rounded corners) for the menu bar and the menu: faint outline, solid "!".
local function roundedTriangle(pts, r)
  local coords = {}
  local n = #pts
  for i = 1, n do
    local p, v, q = pts[(i - 2) % n + 1], pts[i], pts[i % n + 1]
    local function toward(a, b)
      local dx, dy = b.x - a.x, b.y - a.y
      local len = math.sqrt(dx * dx + dy * dy)
      return { x = a.x + dx * r / len, y = a.y + dy * r / len }
    end
    local a1, b1 = toward(v, p), toward(v, q)
    coords[#coords + 1] = { x = a1.x, y = a1.y }
    coords[#coords + 1] = { x = b1.x, y = b1.y, c1x = v.x, c1y = v.y, c2x = v.x, c2y = v.y }
  end
  return coords
end
local function drawWarn(c, s) -- s = size in points
  local k = s / 18
  c[1] = { type = "segments", action = "stroke", closed = true, strokeColor = { white = 0, alpha = 0.4 },
    strokeWidth = 1.5 * k, strokeJoinStyle = "round",
    coordinates = roundedTriangle({ { x = 9 * k, y = 2.2 * k }, { x = 16.6 * k, y = 15.6 * k }, { x = 1.4 * k, y = 15.6 * k } }, 3 * k) }
  c[2] = { type = "rectangle", action = "fill", fillColor = { white = 0 }, roundedRectRadii = { xRadius = .8 * k, yRadius = .8 * k },
    frame = { x = 8.2 * k, y = 6.6 * k, w = 1.6 * k, h = 4.8 * k } }
  c[3] = { type = "circle", action = "fill", fillColor = { white = 0 }, center = { x = 9 * k, y = 13.2 * k }, radius = 0.95 * k }
end
local function warnIcon()
  local c = hs.canvas.new({ x = 0, y = 0, w = 18, h = 18 })
  drawWarn(c, 18)
  local img = c:imageFromCanvas()
  c:delete()
  return img
end

missingPerms = function()
  local m = {}
  if not hs.accessibilityState() then m[#m + 1] = "Accessibility" end
  if not hs.screenRecordingState() then m[#m + 1] = "Screen Recording" end
  return m
end

-- Notifications go through Hermetic's notifier helper so they show Hermetic's name and icon.
local function notify(title, body)
  local app = hs.application.pathForBundleID and hs.application.pathForBundleID("io.github.pjbacelar.hermetic")
  local helper = app and (app .. "/Contents/Helpers/Hermetic Notifier.app")
  if helper and hs.fs.attributes(helper) then
    hs.task.new("/usr/bin/open", nil, { "-g", helper, "--args", "--title", title, "--body", body }):start()
  else
    hs.notify.new(function() openUI() end, { title = title, informativeText = body,
      actionButtonTitle = "Open", hasActionButton = true, withdrawAfter = 0 }):send()
  end
end

-- Export and import settings ---------------------------------------------------------------------
-- One JSON file with everything you set: shortcuts, layouts, grids per monitor, look and feel.
-- Import replaces the current settings with the file's (anything the file leaves out goes back to
-- its default) and reloads the engine.
local EXPORT_SKIP = { knownScreens = true } -- this Mac's monitor sizes, relearned on the next one
local function exportJSON()
  local out = {}
  for k, v in pairs(CFG) do if DEFAULTS[k] ~= nil and not EXPORT_SKIP[k] then out[k] = copy(v) end end
  return hs.json.encode({ hermetic = VERSION, exported = os.date("!%Y-%m-%dT%H:%M:%SZ"), settings = out }, true)
end

local function exportSettings(path)
  if type(path) ~= "string" or path == "" then
    path = os.getenv("HOME") .. "/Downloads/hermetic-settings-" .. os.date("%Y-%m-%d") .. ".json"
  end
  local f, err = io.open(path, "w")
  if not f then return notify("Couldn't export settings", tostring(err)) end
  f:write(exportJSON()); f:close()
  hs.task.new("/usr/bin/open", nil, { "-R", path }):start()
  notify("Settings exported", path:gsub("^" .. os.getenv("HOME"), "~"))
end

local function importSettings(path)
  if type(path) ~= "string" or path == "" then
    hs.focus()
    local picked = hs.dialog.chooseFileOrFolder("Import Hermetic settings", os.getenv("HOME") .. "/Downloads", true, false, false, { "json" })
    path = picked and (picked["1"] or picked[1])
    if not path then return end
  end
  local f = io.open(path, "r")
  local raw = f and f:read("a")
  if f then f:close() end
  local ok, data = pcall(hs.json.decode, raw or "")
  if not ok or type(data) ~= "table" then return notify("Couldn't import settings", "That file isn't valid JSON.") end
  local src = type(data.settings) == "table" and data.settings or data -- a bare settings table works too
  local new, n = copy(DEFAULTS), 0
  for k, v in pairs(src) do
    if DEFAULTS[k] ~= nil and not EXPORT_SKIP[k] and type(v) == type(DEFAULTS[k]) then new[k] = copy(v); n = n + 1 end
  end
  if n == 0 then return notify("Couldn't import settings", "No Hermetic settings found in that file.") end
  new.knownScreens = CFG.knownScreens
  CFG = new
  save()
  notify("Settings imported", "Hermetic is reloading with them.")
  hs.timer.doAfter(0.5, hs.reload) -- reload runs the usual migrations and rebinds everything
end

local lastMissing = nil
local function updateMenuIcon()
  local miss = missingPerms()
  local key = table.concat(miss, ",")
  if menu then
    if #miss > 0 then
      menu:setIcon(warnIcon(), true)
      menu:setTooltip("Hermetic needs " .. table.concat(miss, " and ") .. " permission")
    else
      menu:setIcon(menuIcon(), true)
      menu:setTooltip("Hermetic")
    end
  end
  if key ~= lastMissing then
    if #miss > 0 and lastMissing ~= nil or (#miss > 0 and lastMissing == nil) then
      local title = "Hermetic needs permissions"
      local body = table.concat(miss, " and ") .. " is off for Hammerspoon, so " ..
        (hs.fnutils.contains(miss, "Accessibility") and "shortcuts and window moves won't work." or "window pictures, recordings and screenshots won't work.")
      notify(title, body)
    end
    lastMissing = key
  end
end
PermWatch = hs.timer.doEvery(5, updateMenuIcon)

local function applyMenuBar()
  if CFG.menuBarIcon and not menu then
    menu = hs.menubar.new()
    menu:setIcon(menuIcon(), true)
    menu:setTooltip("Hermetic")
    menu:setMenu(menuItems)
    updateMenuIcon()
  elseif not CFG.menuBarIcon and menu then
    menu:delete(); menu = nil
  end
end

-- Settings window -------------------------------------------------------------------------------
local ui, uiTimer = nil, nil
local uiDragOrigin = nil
local UI_FILE = hs.configdir .. "/hermetic/ui.html"

local function uiState()
  local actions = {}
  for _, a in ipairs(ACTIONS) do
    local k = keyFor(a)
    local sys = (k.key ~= "" and k.enabled) and hs.hotkey.systemAssigned(k.mods, k.key) or false
    actions[#actions + 1] = { id = a.id, group = a.group, name = a.name, desc = a.desc,
      mods = k.mods, key = k.key, enabled = k.enabled, system = sys and true or false,
      defaultKey = a.key }
  end
  local screens, seen = {}, {}
  CFG.knownScreens = CFG.knownScreens or {}
  local learned = false
  CFG.knownScreens[""], CFG.monitors[""] = nil, nil -- a display that briefly reported no name
  for _, sc in ipairs(hs.screen.allScreens()) do
    local name = sc:name() or ""
    if name == "" then goto continue end
    local cols, rows = gridFor(sc)
    local m, f = CFG.monitors[name] or {}, sc:fullFrame()
    local k = CFG.knownScreens[name]
    if not k or k.w ~= f.w or k.h ~= f.h then CFG.knownScreens[name] = { w = f.w, h = f.h }; learned = true end
    seen[name] = true
    screens[#screens + 1] = { name = name, cols = cols, rows = rows, gap = m.gap or CFG.gap,
      w = f.w, h = f.h, connected = true, builtin = name:find("Built%-in") ~= nil,
      main = sc == hs.screen.mainScreen() }
    ::continue::
  end
  if learned then save() end
  -- Disconnected monitors: anything seen before, configured, or used by a layout.
  local names = {}
  for n in pairs(CFG.knownScreens) do names[n] = true end
  for n in pairs(CFG.monitors) do names[n] = true end
  for _, L in ipairs(CFG.layouts) do
    for _, v in ipairs(L.variants or {}) do for _, n in ipairs(v.monitors or {}) do if n ~= "all" then names[n] = true end end end
  end
  local off = {}
  for n in pairs(names) do if not seen[n] and n ~= "" then off[#off + 1] = n end end
  table.sort(off)
  for _, name in ipairs(off) do
    local m, k = CFG.monitors[name] or {}, CFG.knownScreens[name]
    screens[#screens + 1] = { name = name, cols = m.cols or 4, rows = m.rows or 2, gap = m.gap or CFG.gap,
      w = k and k.w or 1600, h = k and k.h or 1000, connected = false,
      builtin = name:find("Built%-in") ~= nil }
  end
  local layouts = {}
  for _, L in ipairs(CFG.layouts) do
    local sys = (L.key ~= "") and hs.hotkey.systemAssigned(L.mods, L.key) or false
    layouts[#layouts + 1] = { id = L.id, name = L.name, mods = L.mods, key = L.key, enabled = true,
      minimizeOthers = L.minimizeOthers, variants = L.variants, system = sys and true or false }
  end
  return {
    actions = actions,
    usage = USAGE,
    layouts = layouts,
    settings = {
      gap = CFG.gap, animation = CFG.animation, swapAnimation = CFG.swapAnimation,
      cornerRadius = CFG.cornerRadius, ghostScale = CFG.ghostScale, startAtLogin = CFG.startAtLogin,
      menuBarIcon = CFG.menuBarIcon, fitMinWidths = CFG.fitMinWidths ~= false, dragEnabled = CFG.dragSwap.enabled, dragMods = CFG.dragSwap.mods,
      newWindow = CFG.newWindow or DEFAULTS.newWindow,
    },
    perms = { accessibility = hs.accessibilityState(), screenRecording = hs.screenRecordingState() },
    screens = screens,
    version = VERSION,
    hsVersion = hs.processInfo.version,
  }
end

local function push()
  if ui then ui:evaluateJavaScript("window.render && render(" .. hs.json.encode(uiState()) .. ")") end
end

local NUMERIC = { gap = { 0, 64 }, animation = { 0, 1 }, swapAnimation = { 0, 1 }, cornerRadius = { 0, 40 },
  ghostScale = { 0.2, 1 } }
local MONITOR_LIMITS = { cols = { 1, 16 }, rows = { 1, 6 }, gap = { 0, 64 } }

local function onMessage(msg)
  local m = msg.body
  if type(m) ~= "table" then return end
  if m.type == "ready" then
    push()
  elseif m.type == "setKey" then
    local a = hs.fnutils.find(ACTIONS, function(x) return x.id == m.id end)
    if not a then return end
    local k = keyFor(a)
    CFG.keys[m.id] = { mods = m.mods or k.mods, key = (m.key ~= nil) and m.key or k.key,
      enabled = (m.enabled == nil) and k.enabled or m.enabled }
    save(); bindAll(); push()
  elseif m.type == "layoutSet" then
    local L = hs.fnutils.find(CFG.layouts, function(x) return x.id == m.id end)
    if not L then return end
    if m.name ~= nil then L.name = tostring(m.name) end
    if m.enabled ~= nil then L.enabled = m.enabled and true or false end
    if m.minimizeOthers ~= nil then L.minimizeOthers = m.minimizeOthers and true or false end
    if m.key ~= nil then L.key = m.key end
    if m.mods ~= nil then L.mods = m.mods end
    if type(m.monitors) == "table" and #m.monitors > 0 then L.monitors = m.monitors end
    save(); bindAll(); push()
  elseif m.type == "layoutUpdate" then -- the editor's Apply Changes: name, shortcut, and variations
    local L = hs.fnutils.find(CFG.layouts, function(x) return x.id == m.id end)
    if not L then return end
    if type(m.name) == "string" and m.name ~= "" then L.name = m.name end
    if type(m.mods) == "table" then L.mods = m.mods end
    if type(m.key) == "string" then L.key = m.key end
    if m.minimizeOthers ~= nil then L.minimizeOthers = m.minimizeOthers and true or false end
    if type(m.variants) == "table" then
      local keep = {}
      for _, mv in ipairs(m.variants) do
        local v = hs.fnutils.find(L.variants, function(x) return x.id == mv.id end)
        if v then
          if type(mv.monitors) == "table" and #mv.monitors > 0 then v.monitors = mv.monitors end
          keep[#keep + 1] = v
        end
      end
      if #keep > 0 then L.variants = keep end
    end
    save(); bindAll(); push()
  elseif m.type == "layoutDelete" then
    CFG.layouts = hs.fnutils.filter(CFG.layouts, function(x) return x.id ~= m.id end)
    save(); bindAll(); push()
  elseif m.type == "layoutApply" then
    local L = hs.fnutils.find(CFG.layouts, function(x) return x.id == m.id end)
    if L then applyLayout(L) end
  elseif m.type == "layoutCapture" then
    openSaveLayout(screenNamed(m.monitor))
  elseif m.type == "resetKey" then
    CFG.keys[m.id] = nil
    save(); bindAll(); push()
  elseif m.type == "setting" then
    local v = m.value
    if NUMERIC[m.name] then
      v = tonumber(v)
      if not v then return push() end
      v = math.max(NUMERIC[m.name][1], math.min(NUMERIC[m.name][2], v))
      CFG[m.name] = v
    elseif m.name == "startAtLogin" or m.name == "menuBarIcon" then CFG[m.name] = v and true or false
    elseif m.name == "fitMinWidths" then
      CFG.fitMinWidths = v and true or false
      reflowAll()
    elseif m.name == "dragEnabled" then CFG.dragSwap.enabled = v and true or false
    elseif m.name == "dragMods" and type(v) == "table" then CFG.dragSwap.mods = v
    elseif m.name == "newWindow" and type(v) == "table" then
      local cur = CFG.newWindow or copy(DEFAULTS.newWindow)
      for _, f in ipairs({ "kind", "bundleID", "appName", "command", "role", "url" }) do
        if type(v[f]) == "string" then cur[f] = v[f] end
      end
      CFG.newWindow = cur
    else return end
    save(); applyGlobals(); applyMenuBar(); applyDragSwap(); push()
  elseif m.type == "close" then
    hideUI()
  elseif m.type == "dragStart" and ui then
    uiDragOrigin = ui:topLeft()
  elseif m.type == "dragMove" and ui and uiDragOrigin then
    ui:topLeft({ x = uiDragOrigin.x + (tonumber(m.dx) or 0), y = uiDragOrigin.y + (tonumber(m.dy) or 0) })
  elseif m.type == "monitor" and type(m.name) == "string" and MONITOR_LIMITS[m.field] then
    local v = tonumber(m.value)
    if not v then return push() end
    local lim = MONITOR_LIMITS[m.field]
    v = math.floor(math.max(lim[1], math.min(lim[2], v)) + 0.5)
    CFG.monitors[m.name] = CFG.monitors[m.name] or {}
    CFG.monitors[m.name][m.field] = v
    save(); push()
  elseif m.type == "forgetMonitor" and type(m.name) == "string" then
    CFG.monitors[m.name] = nil
    save(); push()
  elseif m.type == "recordStart" then
    unbindAll(); SwapTap:stop()
  elseif m.type == "recordEnd" then
    bindAll(); applyDragSwap()
  elseif m.type == "perm" then
    if m.which == "accessibility" then
      hs.accessibilityState(true)
      hs.urlevent.openURL("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    elseif m.which == "screenRecording" then
      hs.screenRecordingState(true)
      hs.urlevent.openURL("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    end
  elseif m.type == "exportSettings" then exportSettings(m.path)
  elseif m.type == "importSettings" then importSettings(m.path)
  elseif m.type == "resetAll" then
    CFG = copy(DEFAULTS)
    save(); applyGlobals(); applyMenuBar(); applyDragSwap(); bindAll(); push()
  elseif m.type == "link" and type(m.url) == "string" and m.url:match("^https://") then
    hs.urlevent.openURL(m.url)
  end
end

local userContent = hs.webview.usercontent.new("hermetic")
userContent:setCallback(onMessage)

-- Closing or minimising the window hides it to the menu bar; it keeps its state for next time.
local function hideUI()
  if not ui then return end
  ui:hide()
  if uiTimer then uiTimer:stop(); uiTimer = nil end
  bindAll(); applyDragSwap() -- in case it was mid-recording a shortcut
end

local APP_ID = "io.github.pjbacelar.hermetic"
local function nativeAppInstalled()
  return hs.application.pathForBundleID and hs.application.pathForBundleID(APP_ID) ~= nil
    and hs.fs.attributes("/Applications/Hermetic.app/Contents/MacOS/Hermetic") ~= nil
end

openUI = function()
  if nativeAppInstalled() then
    -- Tell the app where the menu bar icon is, so the window can zoom out of it (and back on close).
    local f = menu and menu:frame()
    if f then
      hs.execute(string.format('defaults write %s MenuIconFrame -string "%d,%d,%d,%d"', APP_ID, f.x, f.y, f.w, f.h))
    end
    hs.application.launchOrFocusByBundleID(APP_ID)
    return
  end
  if ui then
    ui:show(); ui:bringToFront(true); hs.focus(); push()
    if not uiTimer then uiTimer = hs.timer.doEvery(2, push) end
    return
  end
  local f = io.open(UI_FILE, "r")
  if not f then hs.alert.show("Hermetic: missing " .. UI_FILE); return end
  local html = f:read("*a"); f:close()
  local sc = hs.screen.mainScreen():frame()
  local w, h = 980, math.min(900, sc.h - 80)
  ui = hs.webview.new({ x = sc.x + (sc.w - w) / 2, y = sc.y + (sc.h - h) / 2, w = w, h = h }, {}, userContent)
  ui:windowStyle({ "borderless", "closable", "resizable" }) -- no title bar; the page draws its own close button
    :transparent(true)
    :shadow(true)
    :windowTitle("Hermetic")
    :allowTextEntry(true)
    :closeOnEscape(false)
    :deleteOnClose(false) -- close = hide, not destroy
    :windowCallback(function(action) if action == "closing" then hideUI() end end)
    :html(html)
    :show()
  ui:bringToFront(true)
  hs.focus()
  uiTimer = hs.timer.doEvery(2, push) -- keeps permission status live while open
end

-- Minimise goes to the menu bar too: undo the minimise and hide the window instead.
-- A window with a minimum width that closes or minimizes gives its columns back to the others.
hs.window.filter.default:subscribe({ hs.window.filter.windowDestroyed, hs.window.filter.windowMinimized }, function(win, _, event)
  local id = win and win:id()
  local sl = id and slots[id]
  if not sl then return end
  slots[id] = nil
  local wide = minWidth[id]
  if event == hs.window.filter.windowDestroyed then minWidth[id] = nil end
  if wide and CFG.fitMinWidths then reflowSoon(sl.screen, sl.cols, sl.rows) end
end)

UIMinWatcher = hs.window.filter.new(false):setAppFilter("Hammerspoon", { allowTitles = { "Hermetic" } })
UIMinWatcher:subscribe(hs.window.filter.windowMinimized, function(win)
  win:unminimize()
  hideUI()
end)

hs.urlevent.bind("hermetic", function() openUI() end)
hs.dockIconClickCallback = function() openUI() end -- reopening Hammerspoon opens Hermetic

-- "Save as layout" modal -----------------------------------------------------------------------
local modal = nil
local MODAL_FILE = hs.configdir .. "/hermetic/save-layout.html"
local modalContent = hs.webview.usercontent.new("hermeticModal")

local function closeModal()
  if modal then local m = modal; modal = nil; m.view:delete() end
  bindAll(); applyDragSwap()
end

modalContent:setCallback(function(msg)
  local m = msg.body
  if type(m) ~= "table" or not modal then return end
  if m.type == "recordStart" then unbindAll(); SwapTap:stop()
  elseif m.type == "recordEnd" then -- keep hotkeys off until the modal closes
  elseif m.type == "cancel" then closeModal()
  elseif m.type == "save" then
    local cap = modal.capture
    local monitors = (type(m.monitors) == "table" and #m.monitors > 0) and m.monitors or { "all" }
    local now = math.floor(hs.timer.secondsSinceEpoch() * 1000)
    local variant = { id = "V" .. now, monitors = monitors, cols = cap.cols, rows = cap.rows, items = cap.items }
    local target = type(m.target) == "string" and hs.fnutils.find(CFG.layouts, function(x) return x.id == m.target end)
    local msg
    if target then -- a variation of an existing layout; it replaces any variation for the same displays
      local function covers(v)
        for _, a in ipairs(v.monitors) do for _, b in ipairs(monitors) do if a == b then return true end end end
        return false
      end
      target.variants = hs.fnutils.filter(target.variants, function(v) return not covers(v) end)
      target.variants[#target.variants + 1] = variant
      msg = "Added a variation to " .. target.name
    else
      CFG.layouts[#CFG.layouts + 1] = { id = "L" .. now,
        name = (type(m.name) == "string" and m.name ~= "") and m.name or ("Layout " .. (#CFG.layouts + 1)),
        mods = (type(m.mods) == "table") and m.mods or HYPER, key = m.key or "",
        minimizeOthers = true, variants = { variant } }
      msg = "Saved layout: " .. CFG.layouts[#CFG.layouts].name
    end
    save(); bindAll()
    closeModal()
    push()
    hs.alert.show(msg)
  end
end)

openSaveLayout = function(scr)
  if modal then modal.view:bringToFront(true); return end
  scr = scr or activeScreen()
  local cap = captureItems(scr)
  if not cap then hs.alert.show("No windows on this screen to save"); return end
  local f = io.open(MODAL_FILE, "r")
  if not f then hs.alert.show("Hermetic: missing " .. MODAL_FILE); return end
  local html = f:read("*a"); f:close()
  local screens = {}
  for _, sc in ipairs(hs.screen.allScreens()) do screens[#screens + 1] = sc:name() end
  local existing = {}
  for _, L in ipairs(CFG.layouts) do existing[#existing + 1] = { id = L.id, name = L.name } end
  local data = { name = "Layout " .. (#CFG.layouts + 1), key = nextLayoutKey(), mods = HYPER, layouts = existing,
    screens = screens, source = cap.source, cols = cap.cols, rows = cap.rows, items = cap.items }
  html = html:gsub("__DATA__", function() return hs.json.encode(data) end)
  local sf = scr:frame()
  local w, h = 460, 560
  local view = hs.webview.new({ x = sf.x + (sf.w - w) / 2, y = sf.y + (sf.h - h) / 2, w = w, h = h }, {}, modalContent)
  view:windowStyle({ "titled", "closable" })
    :windowTitle("Save layout")
    :allowTextEntry(true)
    :closeOnEscape(false)
    :deleteOnClose(true)
    :level(hs.drawing.windowLevels.modalPanel)
    :windowCallback(function(action) if action == "closing" and modal then modal = nil; bindAll(); applyDragSwap() end end)
    :html(html)
    :show()
  modal = { view = view, capture = cap }
  view:bringToFront(true)
  hs.focus()
end

-- Start ---------------------------------------------------------------------------------------
bindAll()
applyDragSwap()
applyMenuBar()

-- Exposed for checks from the `hs` CLI without moving anything.
Hermetic = { open = function() openUI() end, state = uiState, cfg = function() return CFG end, span = span }
WM = Hermetic -- older checks

-- Bridge for the native Hermetic.app (talks to us through the `hs` CLI).
Hermetic.stateJSON = function() return hs.json.encode(uiState()) end
Hermetic.exportJSON = exportJSON
local recordGuard = nil
Hermetic.msg64 = function(b64)
  local ok, t = pcall(hs.json.decode, hs.base64.decode(b64))
  if not ok or type(t) ~= "table" then return "bad" end
  if t.type == "recordStart" then -- never leave hotkeys off if the app goes away mid-recording
    if recordGuard then recordGuard:stop() end
    recordGuard = hs.timer.doAfter(20, function() bindAll(); applyDragSwap() end)
  elseif t.type == "recordEnd" and recordGuard then recordGuard:stop(); recordGuard = nil end
  onMessage({ body = t })
  return "ok"
end
