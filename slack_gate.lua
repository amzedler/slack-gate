-- slack_gate.lua
-- A mindful typing gate for Slack, incorporating UX research on friction-based
-- behavior change. Uses Hammerspoon: https://www.hammerspoon.org
--
-- Required permission: System Settings → Privacy & Security → Accessibility
-- (Hammerspoon will prompt on first launch after config reload)

local M = {}

-- ── Configuration ─────────────────────────────────────────────────────────────

local CFG = {
  slack_bundle   = "com.tinyspeck.slackmacgap",
  unlock_secs    = 60,    -- keyboard stays unlocked for this long after passing the gate

  -- Escalating friction tiers, keyed by session number today.
  -- Sessions beyond the last key use default_tier.
  tiers = {
    [1] = { timer_secs = 10, require_intent = false },   -- first two sessions: gentle
    [2] = { timer_secs = 10, require_intent = false },
    [3] = { timer_secs = 20, require_intent = false },   -- sessions 3-4: longer pause
    [4] = { timer_secs = 20, require_intent = false },
  },
  default_tier   = { timer_secs = 30, require_intent = true },  -- session 5+: intent required

  -- Optional: paste your Slack user token to enable DND snooze when the gate locks.
  -- Create an app at api.slack.com/apps with the dnd:write scope.
  slack_token    = nil,
  dnd_snooze_mins = 120,

  -- Schedule: gate is only active during these weekday (Mon–Fri) windows.
  -- Times are in the timezone below. Gate is OFF outside these windows.
  schedule_tz = "America/New_York",
  schedule_windows = {
    { from = {10, 30}, to = {13,  0} },   -- 10:30am – 1:00pm
    { from = {14,  0}, to = {17,  0} },   -- 2:00pm  – 5:00pm
  },
}

-- ── Observations (rotated on each gate display) ───────────────────────────────

local OBSERVATIONS = {
  "Most Slack messages wait just fine for an hour.",
  "The cost of a context switch is typically 23 minutes of recovery.",
  "Notifications create urgency. Actual urgency is rarer.",
  "You were focused. That's worth protecting.",
  "Responding faster doesn't make work go better.",
  "What feels urgent right now probably isn't.",
  "Deep work is rare. That makes it valuable.",
  "Being constantly available costs more than it returns.",
  "The message will still be there in 15 seconds.",
  "Slack rewards reactivity. You get to choose something different.",
  "A slower reply is often a better reply.",
  "Checking once less today compounds over weeks.",
  "Most Slack conversations can wait. Most feelings of urgency cannot.",
  "You chose to focus earlier. That version of you was right.",
}

-- ── Overlay HTML ──────────────────────────────────────────────────────────────

local HTML = [=[
<!DOCTYPE html>
<html><head><meta charset="UTF-8"><style>
* { box-sizing: border-box; margin: 0; padding: 0; }

body {
  font-family: -apple-system, "SF Pro Text", sans-serif;
  background: rgba(9, 9, 13, 0.97);
  color: #f2f2f7;
  height: 100vh;
  display: flex;
  align-items: center;
  justify-content: center;
  overflow: hidden;
  -webkit-font-smoothing: antialiased;
  user-select: none;
}

.card {
  text-align: center;
  width: 440px;
  padding: 0 8px;
}

/* ── Top row: last-visit + session dots ── */
.meta {
  display: flex;
  justify-content: space-between;
  align-items: center;
  margin-bottom: 32px;
  font-size: 13px;
  color: #aeaeb2;
}
.dots { display: flex; gap: 7px; align-items: center; }
.dot {
  width: 7px; height: 7px; border-radius: 50%;
  background: #2c2c2e;
  transition: background 0.4s;
}
.dot.filled  { background: #636366; }
.dot.current { background: #c7c7cc; }

/* ── Breathing ring ── */
.ring-wrap {
  margin: 0 auto 30px;
  width: 96px; height: 96px;
  position: relative;
  display: flex; align-items: center; justify-content: center;
}
.ring-bg {
  position: absolute; inset: 0;
  border-radius: 50%;
  border: 1.5px solid rgba(255,255,255,0.10);
}
#ring-canvas { position: absolute; inset: 0; border-radius: 50%; }
.ring-count {
  font-size: 36px;
  font-weight: 300;
  color: rgba(255,255,255,0.92);
  font-variant-numeric: tabular-nums;
  letter-spacing: -1px;
  position: relative; z-index: 1;
}

/* ── Observation ── */
.observation {
  font-size: 20px;
  color: #e8e8ed;
  line-height: 1.55;
  margin-bottom: 20px;
  min-height: 58px;
}

/* ── Next free window ── */
.next-free {
  font-size: 14px;
  color: #8e8e93;
  margin-bottom: 8px;
  min-height: 18px;
}
.next-free strong {
  color: #c7c7cc;
  font-weight: 500;
}

/* ── Focus goal ── */
.goal {
  font-size: 13px;
  color: #636366;
  font-style: italic;
  margin-bottom: 28px;
  min-height: 18px;
}

/* ── Intent input ── */
.intent { display: none; margin-bottom: 18px; text-align: left; }
.intent.show { display: block; }
.intent-label { font-size: 13px; color: #aeaeb2; margin-bottom: 8px; }
.intent input {
  width: 100%;
  background: rgba(255,255,255,0.07);
  border: 1px solid rgba(255,255,255,0.12);
  border-radius: 10px;
  padding: 11px 14px;
  color: #f2f2f7;
  font-size: 15px;
  font-family: inherit;
  outline: none;
  transition: border-color 0.2s;
}
.intent input::placeholder { color: #48484a; }
.intent input:focus { border-color: rgba(255,255,255,0.25); }
.word-hint {
  font-size: 12px; color: #48484a;
  margin-top: 7px; text-align: right;
  transition: color 0.2s; height: 16px;
}
.word-hint.ready { color: #8e8e93; }

/* ── Enter button ── */
.enter-btn {
  display: none; width: 100%;
  padding: 13px;
  background: rgba(255,255,255,0.09);
  border: 1px solid rgba(255,255,255,0.13);
  border-radius: 11px;
  color: #e8e8ed;
  font-size: 15px; font-family: inherit;
  cursor: pointer;
  margin-bottom: 16px;
  transition: background 0.15s, border-color 0.15s;
}
.enter-btn.show { display: block; }
.enter-btn:hover { background: rgba(255,255,255,0.14); border-color: rgba(255,255,255,0.20); }

/* ── Override link ── */
.override-link {
  font-size: 12px; color: #48484a;
  cursor: pointer;
  transition: color 0.2s;
}
.override-link:hover { color: #8e8e93; }

/* ── Classification modal ── */
.classify {
  display: none; position: fixed; inset: 0;
  background: rgba(9,9,13,0.98);
  align-items: center; justify-content: center; flex-direction: column;
}
.classify.show { display: flex; }
.classify-q { font-size: 15px; color: #aeaeb2; margin-bottom: 22px; }
.classify-opts { display: flex; flex-direction: column; gap: 10px; width: 280px; }
.classify-opt {
  padding: 13px 18px;
  background: rgba(255,255,255,0.05);
  border: 1px solid rgba(255,255,255,0.09);
  border-radius: 11px;
  color: #c7c7cc; font-size: 15px; font-family: inherit;
  cursor: pointer; text-align: left;
  transition: background 0.15s, color 0.15s;
}
.classify-opt:hover { background: rgba(255,255,255,0.10); color: #f2f2f7; }
</style></head>
<body>
<div class="card">
  <div class="meta">
    <span id="last-visit"></span>
    <div class="dots" id="dots"></div>
  </div>

  <div class="ring-wrap">
    <div class="ring-bg"></div>
    <canvas id="ring-canvas" width="96" height="96"></canvas>
    <span class="ring-count" id="ring-count">–</span>
  </div>

  <p class="observation" id="obs"></p>
  <p class="next-free" id="next-free"></p>
  <p class="goal" id="goal"></p>

  <div class="intent" id="intent-section">
    <div class="intent-label">What are you heading in for?</div>
    <input id="intent-input" type="text"
           placeholder="e.g. following up with Sarah on the budget…"
           autocomplete="off" />
    <div class="word-hint" id="word-hint">4 words minimum</div>
  </div>

  <button class="enter-btn" id="enter-btn" onclick="doEnter()">Take me in</button>
  <span class="override-link" onclick="doOverride()">I really need it now</span>
</div>

<div class="classify" id="classify">
  <p class="classify-q">What's bringing you in right now?</p>
  <div class="classify-opts">
    <button class="classify-opt" onclick="doClassify('dm')">Respond to DM</button>
    <button class="classify-opt" onclick="doClassify('catchup')">Catch Up</button>
    <button class="classify-opt" onclick="doClassify('habit')">Habit</button>
  </div>
</div>

<script>
let timerTotal = 15, timerLeft = 15, timerTick = null;
let requireIntent = false;

const canvas = document.getElementById('ring-canvas');
const ctx    = canvas.getContext('2d');

function drawRing(progress) {
  ctx.clearRect(0, 0, 96, 96);
  if (progress <= 0) return;
  const cx = 48, cy = 48, r = 44.5;
  ctx.beginPath();
  ctx.arc(cx, cy, r, -Math.PI/2, -Math.PI/2 + 2*Math.PI*progress);
  ctx.strokeStyle = 'rgba(255,255,255,0.20)';
  ctx.lineWidth = 1.5;
  ctx.lineCap  = 'round';
  ctx.stroke();
}

function init(d) {
  timerTotal    = d.timerSecs;
  timerLeft     = d.timerSecs;
  requireIntent = d.requireIntent || false;

  // ── Last visit ──
  const lv = document.getElementById('last-visit');
  if (d.lastVisitTs) {
    const mins = Math.floor((Date.now()/1000 - d.lastVisitTs) / 60);
    if      (mins <  1)  lv.textContent = 'Last visit: just now';
    else if (mins < 60)  lv.textContent = 'Last visit: ' + mins + 'm ago';
    else                 lv.textContent = 'Last visit: ' + Math.floor(mins/60) + 'h ago';
  } else {
    lv.textContent = 'First visit today';
  }

  // ── Session dots (up to 8) ──
  const dotsEl = document.getElementById('dots');
  dotsEl.innerHTML = '';
  const total = Math.min(d.sessions + 1, 8);
  for (let i = 0; i < total; i++) {
    const dot = document.createElement('div');
    if      (i < d.sessions)   dot.className = 'dot filled';
    else if (i === d.sessions) dot.className = 'dot current';
    else                       dot.className = 'dot';
    dotsEl.appendChild(dot);
  }

  // ── Observation ──
  document.getElementById('obs').textContent = d.observation;

  // ── Next free window ──
  const nf = document.getElementById('next-free');
  if (d.nextFreeAt) {
    nf.innerHTML = 'Slack available again at <strong>' + d.nextFreeAt + '</strong>';
  } else {
    nf.textContent = '';
  }

  // ── Focus goal ──
  document.getElementById('goal').textContent = d.focusGoal ? 'Focus: ' + d.focusGoal : '';

  // ── Reset UI state ──
  document.getElementById('intent-section').classList.remove('show');
  document.getElementById('enter-btn').classList.remove('show');
  document.getElementById('classify').classList.remove('show');
  const inp = document.getElementById('intent-input');
  inp.value = '';
  inp.removeEventListener('input', onIntentInput);
  inp.addEventListener('input', onIntentInput);
  document.getElementById('word-hint').textContent = '4 words minimum';
  document.getElementById('word-hint').classList.remove('ready');

  // ── Ring + timer ──
  drawRing(0);
  document.getElementById('ring-count').textContent = timerTotal;
  clearInterval(timerTick);
  timerTick = setInterval(tick, 1000);
}

function tick() {
  timerLeft--;
  const el = document.getElementById('ring-count');
  el.textContent = timerLeft > 0 ? timerLeft : '✓';
  drawRing((timerTotal - timerLeft) / timerTotal);
  if (timerLeft <= 0) { clearInterval(timerTick); onTimerDone(); }
}

function onTimerDone() {
  if (requireIntent) {
    document.getElementById('intent-section').classList.add('show');
    document.getElementById('intent-input').focus();
  } else {
    document.getElementById('enter-btn').classList.add('show');
  }
}

function onIntentInput(e) {
  const words = e.target.value.trim().split(/\s+/).filter(w => w.length > 0);
  const wc    = words.length;
  const hint  = document.getElementById('word-hint');
  const btn   = document.getElementById('enter-btn');
  if (wc >= 4) {
    hint.textContent = '✓';
    hint.classList.add('ready');
    btn.classList.add('show');
  } else {
    const rem = 4 - wc;
    hint.textContent = rem + ' more word' + (rem !== 1 ? 's' : '');
    hint.classList.remove('ready');
    btn.classList.remove('show');
  }
}

function doEnter() {
  clearInterval(timerTick);
  const intent = document.getElementById('intent-input').value;
  window.webkit.messageHandlers.slackGate.postMessage({ action: 'enter', intent: intent });
}

function doOverride() {
  clearInterval(timerTick);
  document.getElementById('classify').classList.add('show');
}

function doClassify(reason) {
  window.webkit.messageHandlers.slackGate.postMessage({ action: 'override', reason: reason });
}
</script>
</body></html>
]=]

-- ── State ─────────────────────────────────────────────────────────────────────

local state = {
  gate_locked       = false,
  overlay           = nil,
  overlay_loaded    = false,
  event_tap         = nil,
  app_watcher       = nil,
  spaces_watcher    = nil,
  win_filter        = nil,
  auto_relock_timer = nil,
  schedule_timer    = nil,
  schedule_active   = false,   -- cached; updated every minute, never in the event-tap hot path
  menubar           = nil,
  menubar_timer     = nil,
  paused            = false,
  -- persisted
  sessions_today    = 0,
  last_visit_ts     = nil,
  focus_goal        = nil,
  reason_counts     = {},
}

local just_unlocked = false   -- prevents re-triggering the gate after we activate Slack
local obs_index     = 0

-- ── Persistence (survives config reloads; resets daily) ───────────────────────

local function loadState()
  local today = os.date("%Y-%m-%d")
  if hs.settings.get("slackGate.date") == today then
    state.sessions_today = hs.settings.get("slackGate.sessions")      or 0
    state.last_visit_ts  = hs.settings.get("slackGate.lastVisitTs")
    state.reason_counts  = hs.settings.get("slackGate.reasonCounts")  or {}
  else
    state.sessions_today = 0
    state.last_visit_ts  = nil
    state.reason_counts  = {}
    hs.settings.set("slackGate.date",         today)
    hs.settings.set("slackGate.sessions",     0)
    hs.settings.set("slackGate.lastVisitTs",  nil)
    hs.settings.set("slackGate.reasonCounts", {})
  end
  state.focus_goal = hs.settings.get("slackGate.focusGoal")
end

local function saveSession()
  state.sessions_today = state.sessions_today + 1
  state.last_visit_ts  = os.time()
  hs.settings.set("slackGate.sessions",    state.sessions_today)
  hs.settings.set("slackGate.lastVisitTs", state.last_visit_ts)
end

-- ── Helpers ───────────────────────────────────────────────────────────────────

local function getTier()
  return CFG.tiers[state.sessions_today + 1] or CFG.default_tier
end

local function nextObs()
  obs_index = (obs_index % #OBSERVATIONS) + 1
  return OBSERVATIONS[obs_index]
end

local function slackFrame()
  local app = hs.application.get(CFG.slack_bundle)
  if not app then return nil end
  local win = app:mainWindow()
  return win and win:frame() or nil
end

local function isLocked()
  return state.gate_locked and state.schedule_active
end

-- Returns weekday (0=Sun…6=Sat), hour, minute in the configured timezone.
local function scheduleTOD()
  local out = hs.execute("TZ=" .. CFG.schedule_tz .. " date '+%w %H %M'")
  local wday, h, m = out:match("(%d+) (%d+) (%d+)")
  return tonumber(wday), tonumber(h), tonumber(m)
end

-- Returns true when the gate should be enforced right now.
local function isScheduleActive()
  local wday, h, m = scheduleTOD()
  if wday == 0 or wday == 6 then return false end   -- weekend
  local now = h * 60 + m
  for _, w in ipairs(CFG.schedule_windows) do
    local from = w.from[1] * 60 + w.from[2]
    local to   = w.to[1]   * 60 + w.to[2]
    if now >= from and now < to then return true end
  end
  return false
end

-- Returns the end time of the active window we're currently in, e.g. "1:00 PM".
-- Used on the overlay so the user knows exactly when Slack will be freely available.
local function nextFreeLabel()
  local wday, h, m = scheduleTOD()
  if wday == 0 or wday == 6 then return nil end
  local now = h * 60 + m
  for _, w in ipairs(CFG.schedule_windows) do
    local from = w.from[1] * 60 + w.from[2]
    local to   = w.to[1]   * 60 + w.to[2]
    if now >= from and now < to then
      local hour12 = w.to[1] % 12
      if hour12 == 0 then hour12 = 12 end
      local ampm = w.to[1] >= 12 and "PM" or "AM"
      return string.format("%d:%02d %s", hour12, w.to[2], ampm)
    end
  end
  return nil
end

-- Human-readable label for the next schedule transition, e.g. "Free at 1:00 PM (42 min)".
local function nextWindowLabel()
  local wday, h, m = scheduleTOD()
  if wday == 0 or wday == 6 then return "Off — weekend" end
  local now = h * 60 + m

  local transitions = {}
  for _, w in ipairs(CFG.schedule_windows) do
    table.insert(transitions, { time = w.from[1]*60 + w.from[2], active = true,  th = w.from[1], tm = w.from[2] })
    table.insert(transitions, { time = w.to[1]*60   + w.to[2],   active = false, th = w.to[1],   tm = w.to[2]   })
  end
  table.sort(transitions, function(a, b) return a.time < b.time end)

  for _, t in ipairs(transitions) do
    if t.time > now then
      local mins_until = t.time - now
      local hour12     = t.th % 12
      if hour12 == 0 then hour12 = 12 end
      local ampm       = t.th >= 12 and "PM" or "AM"
      local label_time = string.format("%d:%02d %s", hour12, t.tm, ampm)
      if t.active then
        return string.format("Gate on at %s (%d min)", label_time, mins_until)
      else
        return string.format("Free at %s (%d min)", label_time, mins_until)
      end
    end
  end
  return "Gate off for today"
end

-- ── Menubar ───────────────────────────────────────────────────────────────────

local function updateMenubar()
  if not state.menubar then return end
  if not state.last_visit_ts then
    state.menubar:setTitle("🔕")
    return
  end
  local mins = math.floor((os.time() - state.last_visit_ts) / 60)
  if mins < 60 then
    state.menubar:setTitle(string.format("🔕 %dm", mins))
  else
    state.menubar:setTitle(string.format("🔕 %dh", math.floor(mins/60)))
  end
end

local function setupMenubar()
  state.menubar = hs.menubar.new()
  updateMenubar()

  state.menubar:setMenu(function()
    local items = {
      { title = string.format("Sessions today: %d", state.sessions_today), disabled = true },
    }
    table.insert(items, { title = nextWindowLabel(), disabled = true })
    table.insert(items, { title = "-" })
    if state.focus_goal then
      table.insert(items, { title = "Focus: " .. state.focus_goal, disabled = true })
      table.insert(items, { title = "Clear focus goal", fn = function()
        state.focus_goal = nil
        hs.settings.set("slackGate.focusGoal", nil)
      end })
    else
      table.insert(items, { title = "Set focus goal…", fn = function()
        local btn, text = hs.dialog.textPrompt(
          "What are you working on?",
          "This shows on the gate each time you open Slack.",
          state.focus_goal or "", "Set", "Cancel"
        )
        if btn == "Set" and text and #text > 0 then
          state.focus_goal = text
          hs.settings.set("slackGate.focusGoal", text)
        end
      end })
    end
    local reasons = {
      { key = "dm",      label = "Respond to DM" },
      { key = "catchup", label = "Catch Up" },
      { key = "habit",   label = "Habit" },
    }
    local hasReasons = false
    for _, r in ipairs(reasons) do
      if (state.reason_counts[r.key] or 0) > 0 then hasReasons = true; break end
    end
    if hasReasons then
      table.insert(items, { title = "-" })
      table.insert(items, { title = "Today's overrides:", disabled = true })
      for _, r in ipairs(reasons) do
        local n = state.reason_counts[r.key] or 0
        if n > 0 then
          table.insert(items, { title = string.format("  %s: %d", r.label, n), disabled = true })
        end
      end
    end
    table.insert(items, { title = "-" })
    table.insert(items, { title = "Pause gate (10 min)", fn = function() M.pause(600) end })
    table.insert(items, { title = "Stop Slack Gate",     fn = function() M.stop()     end })
    return items
  end)

  state.menubar_timer = hs.timer.doEvery(60, updateMenubar)
end

-- ── Overlay ───────────────────────────────────────────────────────────────────

local function injectInit()
  if not state.overlay then return end
  local tier = getTier()
  local data = {
    timerSecs     = tier.timer_secs,
    requireIntent = tier.require_intent,
    lastVisitTs   = state.last_visit_ts,
    sessions      = state.sessions_today,
    focusGoal     = state.focus_goal,
    observation   = nextObs(),
    nextFreeAt    = nextFreeLabel(),
  }
  state.overlay:evaluateJavaScript("init(" .. hs.json.encode(data) .. ")")
end

local function buildOverlay(frame)
  local uc = hs.webview.usercontent.new("slackGate")
  uc:setCallback(function(msg)
    local body = msg.body
    if     body.action == "enter"    then M.unlock(body.intent, nil)
    elseif body.action == "override" then M.unlock(nil, body.reason)
    end
  end)

  state.overlay = hs.webview.new(frame, {}, uc)
  state.overlay:windowStyle(0)   -- borderless
  state.overlay:level(hs.drawing.windowLevels.floating)
  -- canJoinAllSpaces (1) + fullScreenAuxiliary (256): required to appear in
  -- full-screen Spaces. Without these the overlay stays on the Space it was
  -- created on and vanishes when Slack is full-screen.
  state.overlay:behavior(
    hs.drawing.windowBehaviors.canJoinAllSpaces |
    hs.drawing.windowBehaviors.fullScreenAuxiliary
  )
  state.overlay:allowNewWindows(false)
  state.overlay:html(HTML)

  state.overlay:navigationCallback(function(action)
    if action == "didFinishNavigation" then
      state.overlay_loaded = true
      injectInit()
    end
  end)
end

-- showOverlay retries until Slack's frame is stable. This is needed after
-- Space switches, where frame geometry is stale for ~200-300ms after the
-- NSWorkspaceActiveSpaceDidChangeNotification fires.
local function showOverlay(attempts)
  attempts = attempts or 0
  if attempts > 10 then return end   -- give up after ~1 second of retries

  local frame = slackFrame()
  -- A valid Slack window is at least 400px wide; anything smaller means the
  -- frame query hasn't settled yet after the Space transition.
  if not frame or frame.w < 400 then
    hs.timer.doAfter(0.1, function() showOverlay(attempts + 1) end)
    return
  end

  if not state.overlay then
    buildOverlay(frame)
  else
    state.overlay:frame(frame)
  end

  state.overlay:show()

  if state.overlay_loaded then
    injectInit()
  end
  -- (if not loaded yet, navigationCallback fires injectInit when ready)

  -- Keep overlay aligned if Slack is dragged or resized (windowed mode)
  if not state.win_filter then
    state.win_filter = hs.window.filter.new(false):setAppFilter("Slack")
    state.win_filter:subscribe(hs.window.filter.windowMoved,   function()
      local f = slackFrame()
      if f and state.overlay then state.overlay:frame(f) end
    end)
    state.win_filter:subscribe(hs.window.filter.windowResized, function()
      local f = slackFrame()
      if f and state.overlay then state.overlay:frame(f) end
    end)
  end
end

local function hideOverlay()
  if state.overlay then state.overlay:hide() end
end

-- ── Gate logic ────────────────────────────────────────────────────────────────

function M.unlock(intent, override_reason)
  saveSession()
  updateMenubar()

  if intent and #intent > 0 then
    hs.settings.set("slackGate.lastIntent", intent)
  end
  if override_reason then
    state.reason_counts[override_reason] = (state.reason_counts[override_reason] or 0) + 1
    hs.settings.set("slackGate.reasonCounts", state.reason_counts)
    -- Log override reasons for future weekly review
    local log = hs.settings.get("slackGate.overrideLog") or {}
    table.insert(log, { ts = os.time(), reason = override_reason })
    if #log > 100 then table.remove(log, 1) end
    hs.settings.set("slackGate.overrideLog", log)
  end

  state.gate_locked = false
  just_unlocked     = true
  hideOverlay()

  if state.auto_relock_timer then
    state.auto_relock_timer:stop()
    state.auto_relock_timer = nil
  end

  -- Bring Slack back to front
  local app = hs.application.get(CFG.slack_bundle)
  if app then app:activate() end

  -- Auto-relock after the unlock window expires
  state.auto_relock_timer = hs.timer.doAfter(CFG.unlock_secs, function()
    state.gate_locked       = true
    state.auto_relock_timer = nil
  end)
end

local function lockAndShow()
  if state.paused then return end
  if not state.schedule_active then return end
  state.gate_locked = true
  showOverlay()
end

-- ── Optional: Slack DND snooze ────────────────────────────────────────────────

local function snoozeDND()
  if not CFG.slack_token then return end
  local url = "https://slack.com/api/dnd.setSnooze?num_minutes=" .. CFG.dnd_snooze_mins
  hs.http.asyncPost(url, "", {
    ["Authorization"] = "Bearer " .. CFG.slack_token,
    ["Content-Type"]  = "application/x-www-form-urlencoded",
  }, function(code, body)
    if code ~= 200 then print("Slack Gate DND error:", code) end
  end)
end

-- ── App watcher ───────────────────────────────────────────────────────────────

local function startAppWatcher()
  -- Fires on Cmd+Tab / click to Slack from a normal (non-full-screen) Space.
  state.app_watcher = hs.application.watcher.new(function(name, event, app)
    if event ~= hs.application.watcher.activated then return end

    local bundle = app:bundleID()

    if bundle == CFG.slack_bundle then
      if just_unlocked then
        just_unlocked = false   -- we triggered this activation; skip the gate
        return
      end
      lockAndShow()

    elseif name ~= "Hammerspoon" then
      -- Switched to something else: cancel unlock timer, re-arm gate for next Slack visit
      if state.auto_relock_timer then
        state.auto_relock_timer:stop()
        state.auto_relock_timer = nil
      end
      state.gate_locked = true
      hideOverlay()
    end
  end)
  state.app_watcher:start()

  -- hs.application.watcher does NOT fire when the user swipes / uses Mission
  -- Control to switch to Slack's full-screen Space, because the active app
  -- hasn't changed — only the Space has. hs.spaces.watcher covers that gap.
  state.spaces_watcher = hs.spaces.watcher.new(function()
    -- Delay: NSWorkspaceActiveSpaceDidChangeNotification fires early in the
    -- animation; window geometry is unreliable for ~300ms after the switch.
    hs.timer.doAfter(0.3, function()
      local front = hs.application.frontmostApplication()
      if not front then return end

      if front:bundleID() == CFG.slack_bundle then
        -- Arrived at Slack's Space
        if just_unlocked then return end
        if state.gate_locked then
          showOverlay()   -- frame retry loop handles remaining settling time
        end
      else
        -- Left Slack's Space
        if state.auto_relock_timer then
          state.auto_relock_timer:stop()
          state.auto_relock_timer = nil
        end
        state.gate_locked = true
        hideOverlay()
      end
    end)
  end)
  state.spaces_watcher:start()
end

-- ── Event tap (keyboard blocker) ──────────────────────────────────────────────

local function startEventTap()
  state.event_tap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(e)
    if not isLocked() then return false end
    local front = hs.application.frontmostApplication()
    if front and front:bundleID() == CFG.slack_bundle then
      return true   -- swallow: Slack should not receive this keystroke
    end
    return false
  end)
  state.event_tap:start()
end

-- ── Schedule enforcement timer ────────────────────────────────────────────────

-- Updates the cached schedule_active flag once per minute and enforces
-- window boundaries while Slack is already open.
-- The cache means isLocked() never shells out during the keyDown hot path.
local function applySchedule()
  local was_active          = state.schedule_active
  state.schedule_active     = isScheduleActive()
  local front               = hs.application.frontmostApplication()
  local slackFront          = front and front:bundleID() == CFG.slack_bundle

  if state.schedule_active and not was_active then
    -- A window just opened: show the gate if Slack is frontmost and locked.
    if state.gate_locked and slackFront and not state.paused then
      showOverlay()
    end
  elseif not state.schedule_active and was_active then
    -- A window just closed: hide overlay so Slack is freely accessible.
    hideOverlay()
  end
end

local function startScheduleTimer()
  if state.schedule_timer then state.schedule_timer:stop() end
  state.schedule_timer = hs.timer.doEvery(60, applySchedule)
end

-- ── Public API ────────────────────────────────────────────────────────────────

function M.start()
  -- Required on macOS Sierra+: without this, hs.webview windows are hidden
  -- behind full-screen app windows regardless of level or behavior flags.
  hs.dockicon.hide()

  loadState()
  setupMenubar()
  startAppWatcher()
  startEventTap()
  applySchedule()        -- seed the cache before the first timer tick
  startScheduleTimer()
  snoozeDND()

  -- Handle the case where Slack is already frontmost when the script loads
  local front = hs.application.frontmostApplication()
  if front and front:bundleID() == CFG.slack_bundle then
    lockAndShow()
  end

  print(string.format("Slack Gate: running. Sessions today: %d", state.sessions_today))
end

function M.pause(secs)
  state.paused      = true
  state.gate_locked = false
  hideOverlay()
  if state.event_tap      then state.event_tap:stop()      end
  if state.schedule_timer then state.schedule_timer:stop() end
  hs.alert.show(string.format("Slack Gate paused for %d min", math.floor(secs/60)))
  hs.timer.doAfter(secs, function()
    state.paused = false
    if state.event_tap then state.event_tap:start() end
    state.gate_locked = true
    applySchedule()
    startScheduleTimer()
    hs.alert.show("Slack Gate resumed")
  end)
end

function M.stop()
  if state.event_tap             then state.event_tap:stop()             end
  if state.app_watcher           then state.app_watcher:stop()           end
  if state.spaces_watcher        then state.spaces_watcher:stop()        end
  if state.auto_relock_timer     then state.auto_relock_timer:stop()     end
  if state.schedule_timer        then state.schedule_timer:stop()        end
  if state.menubar_timer         then state.menubar_timer:stop()         end
  if state.menubar           then state.menubar:delete()           end
  if state.win_filter        then state.win_filter:unsubscribeAll() end
  if state.overlay           then state.overlay:delete()           end
  print("Slack Gate: stopped")
end

return M
