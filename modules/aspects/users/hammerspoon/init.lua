-- Hold ⌘Q to quit: a short tap does nothing, holding for `delay` seconds
-- quits the frontmost app, with an overlay showing the app and progress.
--
-- Unlike SlowQuitApps, Hammerspoon runs a normal AppKit event loop, so it
-- answers the quit request loginwindow sends at logout, restart and
-- unattended software updates.

hs.autoLaunch(true)
hs.dockIcon(false)
hs.menuIcon(true)
hs.automaticallyCheckForUpdates(true)

local holdToQuit = {
  delay = 1.0, -- seconds
  -- Apps that get ⌘Q straight through (bundle IDs).
  passthrough = {
    ["com.apple.finder"] = true,
  },
}

local eventTypes = hs.eventtap.event.types
local eventProps = hs.eventtap.event.properties
local keyQ = hs.keycodes.map["q"]
local keyTab = hs.keycodes.map["tab"]

local state = {
  app = nil, -- app being quit while the hold is in progress
  started = nil, -- hs.timer.secondsSinceEpoch() at key-down
  ticker = nil, -- redraw/quit timer
  switcher = false, -- ⌘Tab app switcher open
  quitSelfOnRelease = false, -- Hammerspoon itself quits once ⌘Q is released
}

-- Overlay --------------------------------------------------------------------

local size = 180
local ringRadius = 46
local ringWidth = 8

local function overlayFrame()
  local screen = hs.screen.mainScreen():frame()
  return {
    x = screen.x + (screen.w - size) / 2,
    y = screen.y + (screen.h - size) / 2,
    w = size,
    h = size,
  }
end

local overlay = hs.canvas.new(overlayFrame())
overlay:level(hs.canvas.windowLevels.overlay or hs.canvas.windowLevels.floating)
overlay:behaviorAsLabels({"canJoinAllSpaces", "transient"})
overlay:appendElements(
  {
    id = "background",
    type = "rectangle",
    action = "fill",
    roundedRectRadii = {xRadius = 20, yRadius = 20},
    fillColor = {white = 0.1, alpha = 0.8},
  },
  {
    id = "track",
    type = "circle",
    action = "stroke",
    center = {x = size / 2, y = size / 2 - 12},
    radius = ringRadius,
    strokeWidth = ringWidth,
    strokeColor = {white = 1, alpha = 0.15},
  },
  {
    id = "progress",
    type = "arc",
    action = "stroke",
    arcRadii = false,
    center = {x = size / 2, y = size / 2 - 12},
    radius = ringRadius,
    startAngle = 0,
    endAngle = 0,
    strokeWidth = ringWidth,
    strokeCapStyle = "round",
    strokeColor = {white = 1, alpha = 0.9},
  },
  {
    id = "title",
    type = "text",
    frame = {x = 10, y = size - 46, w = size - 20, h = 24},
    text = "",
    textAlignment = "center",
    textSize = 15,
    textColor = {white = 1, alpha = 0.95},
  }
)

local function showOverlay(app)
  overlay:frame(overlayFrame())
  overlay.title.text = app:name() or ""
  overlay.progress.endAngle = 0
  overlay:show()
end

local function hideOverlay()
  overlay:hide()
end

-- Hold tracking --------------------------------------------------------------

local function cancel()
  if state.ticker then
    state.ticker:stop()
    state.ticker = nil
  end
  state.app = nil
  state.started = nil
  hideOverlay()
end

local function tick()
  if not state.started then
    return
  end
  local elapsed = hs.timer.secondsSinceEpoch() - state.started
  local fraction = math.min(elapsed / holdToQuit.delay, 1)
  overlay.progress.endAngle = 360 * fraction
  if fraction >= 1 then
    local app = state.app
    cancel()
    if not app then
      return
    end
    if app:pid() == hs.processInfo.processID then
      -- Quitting Hammerspoon takes this event tap with it. If ⌘Q were still
      -- held, key repeats would then reach the next frontmost app and quit it
      -- instantly, so wait until the keys are released.
      state.quitSelfOnRelease = true
      return
    end
    app:kill() -- graceful quit, as if ⌘Q reached the app
  end
end

local function quitSelfIfPending()
  if not state.quitSelfOnRelease then
    return false
  end
  state.quitSelfOnRelease = false
  hs.timer.doAfter(0.1, function()
    hs.application.applicationForPID(hs.processInfo.processID):kill()
  end)
  return true
end

local function begin(app)
  state.app = app
  state.started = hs.timer.secondsSinceEpoch()
  showOverlay(app)
  state.ticker = hs.timer.doEvery(1 / 60, tick)
end

-- Only plain ⌘Q is slowed down. ⌃⌘Q (lock screen), ⇧⌘Q (log out) and
-- ⌥⇧⌘Q pass through untouched.
local function isPlainCmd(flags)
  return flags.cmd and not (flags.ctrl or flags.alt or flags.shift or flags.fn)
end

local tap
tap = hs.eventtap.new(
  {eventTypes.keyDown, eventTypes.keyUp, eventTypes.flagsChanged},
  function(event)
    local kind = event:getType()
    local flags = event:getFlags()

    if kind == eventTypes.flagsChanged then
      if not flags.cmd then
        state.switcher = false
        if state.started then
          cancel()
        end
        quitSelfIfPending()
      end
      return false
    end

    local code = event:getKeyCode()

    if kind == eventTypes.keyDown and code == keyTab and flags.cmd then
      state.switcher = true
      return false
    end

    if code ~= keyQ then
      return false
    end

    if kind == eventTypes.keyUp then
      if state.started then
        cancel()
        return true
      end
      return quitSelfIfPending()
    end

    -- keyDown on Q from here on.
    if state.started or state.quitSelfOnRelease then
      return true -- swallow key repeats while holding
    end
    if event:getProperty(eventProps.keyboardEventAutorepeat) ~= 0 then
      -- Still holding after an app quit: don't start on the next app.
      return isPlainCmd(flags)
    end
    if state.switcher or not isPlainCmd(flags) then
      return false
    end

    local app = hs.application.frontmostApplication()
    if not app or holdToQuit.passthrough[app:bundleID() or ""] then
      return false
    end

    begin(app)
    return true
  end
)
tap:start()

-- macOS disables event taps that stall, and they can stop after sleep; keep
-- the tap running.
local watchdog = hs.timer.doEvery(5, function()
  if not tap:isEnabled() then
    tap:start()
  end
end)

local wakeWatcher = hs.caffeinate.watcher.new(function(event)
  if event == hs.caffeinate.watcher.systemDidWake
    or event == hs.caffeinate.watcher.screensDidUnlock then
    cancel()
    tap:stop()
    tap:start()
  end
end)
wakeWatcher:start()

-- Keep references alive so the garbage collector doesn't stop them.
holdToQuit.tap = tap
holdToQuit.watchdog = watchdog
holdToQuit.wakeWatcher = wakeWatcher
holdToQuit.overlay = overlay
_G.holdToQuit = holdToQuit
