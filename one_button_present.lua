-- one-button-present：メニューバーの「▶︎ 発表」から、Chrome に開いているスライドを選んで発表の形にする
--   スライド（聴衆側）→ 選んだ外のディスプレイで全画面
--   発表者画面        → 手元の内蔵ディスプレイで最大化
-- 外のディスプレイが無いときは「試し」：同じ画面の右半分にスライド、左半分に発表者画面（全画面にしない）
--
-- 使い方（~/.hammerspoon/init.lua）：
--   package.path = package.path .. ";" .. os.getenv("HOME") .. "/one-button-present/?.lua"
--   require("one_button_present").start()

local M = {}

M.chromeBundle = "com.google.Chrome"
M.voiceSlidesPort = 8766

local function log(msg)
  print("[one-button-present] " .. msg)
end

local function say(msg)
  log(msg)
  hs.alert.show(msg, 2)
end

-- ------------------------------------------------------------ 画面

local function builtinScreen()
  for _, s in ipairs(hs.screen.allScreens()) do
    if (s:name() or ""):match("Built%-in") or (s:name() or ""):match("Color LCD") then
      return s
    end
  end
  return hs.screen.primaryScreen()
end

M.targetId = nil  -- メニューで選んだ外のディスプレイ

local function externalScreens()
  local home = builtinScreen()
  local out = {}
  for _, s in ipairs(hs.screen.allScreens()) do
    if s:id() ~= home:id() then table.insert(out, s) end
  end
  return out
end

-- スライドを出す画面。外のディスプレイが無ければ nil（試し）
local function targetScreen()
  local ext = externalScreens()
  for _, s in ipairs(ext) do
    if s:id() == M.targetId then return s end
  end
  return ext[1]
end

-- ------------------------------------------------------------ Chrome

local function chromeApp()
  return hs.application.get(M.chromeBundle)
end

-- Chrome の全部の窓のタブ：{ {win=窓の id, idx=タブの番号, title=, url=}, ... }
local function allTabs()
  local ok, json = hs.osascript.javascript([[
var c = Application("Google Chrome"), out = [];
if (c.running()) c.windows().forEach(function (w) {
  w.tabs().forEach(function (t, i) { out.push({ win: w.id(), id: t.id(), idx: i + 1, title: t.title(), url: t.url() }); });
});
JSON.stringify(out);]])
  if not ok then return {} end
  return hs.json.decode(json) or {}
end

-- 選んだタブだけを自分の窓にして一番前に出す（ほかのタブは元の窓に残る。読み込み直さない）
-- 選んだタブだけを自分の窓にして一番前に出す。できなければ false（このときは何もキーを送らない）
-- Chrome の AppleScript の move はタブの中身を捨てて空のタブにする（2026-12-16 確かめた）ので使わない。
-- 同じ URL を新しい窓で開き、開けたのを確かめてから元のタブを閉じる（読み込み直しになる。位置は URL の # に残る）
local function separateTab(tab)
  local url = tab.url:gsub("\\", "\\\\"):gsub('"', '\\"')
  local ok, res = hs.osascript.applescript(string.format([[
tell application "Google Chrome"
  set w to window id %s
  if (count tabs of w) is 1 then
    set index of w to 1
    activate
    return "ok"
  end if
  set n to make new window
  set nid to id of n
  set URL of active tab of n to "%s"
  repeat 50 times
    if URL of active tab of window id nid is "%s" then
      close (every tab of w whose id is %s)
      set index of window id nid to 1
      activate
      return "ok"
    end if
    delay 0.1
  end repeat
  return "fail"
end tell]], tostring(tab.win), url, url, tostring(tab.id)))
  log("separateTab: " .. tostring(ok) .. " " .. tostring(res))
  return ok and res == "ok"
end

-- 前に出ている Chrome の窓が、そのスライドを見せているか
local function frontIs(url)
  local ok, u = hs.osascript.applescript('tell application "Google Chrome" to get URL of active tab of front window')
  return ok and u == url
end

-- 発表者画面のタブ（Egatari の ?presenter=1、Marp の view=presenter、voice-slides の /presenter）
local function isPresenterURL(url)
  return url:match("[?&]presenter=1") or url:match("[?&]view=presenter")
    or url:match("^http://127%.0%.0%.1:%d+/presenter") or url:match("^http://localhost:%d+/presenter")
end

-- 開いたままの発表者画面を閉じる（Egatari の p は開閉の切り替えなので、残っていると閉じてしまう）
local function closePresenterTabs()
  for _, t in ipairs(allTabs()) do
    if isPresenterURL(t.url) then
      hs.osascript.applescript(string.format(
        'tell application "Google Chrome" to close tab %d of window id %d', t.idx, t.win))
    end
  end
end

local function openChromeWindow(url)
  hs.osascript.applescript(string.format([[
tell application "Google Chrome"
  make new window
  set URL of active tab of front window to "%s"
end tell]], url))
end

local function windowIds(app)
  local ids = {}
  for _, w in ipairs(app:allWindows()) do ids[w:id()] = true end
  return ids
end

-- before に無い Chrome の窓が出たら cb(win)。timeout 秒で出なければ cb(nil)
local function waitNewWindow(app, before, timeout, cb)
  local t0 = hs.timer.secondsSinceEpoch()
  local timer
  timer = hs.timer.doEvery(0.1, function()
    for _, w in ipairs(app:allWindows()) do
      if not before[w:id()] then
        timer:stop()
        return cb(w)
      end
    end
    if hs.timer.secondsSinceEpoch() - t0 > timeout then
      timer:stop()
      cb(nil)
    end
  end)
end

local function key(app, mods, k)
  hs.eventtap.keyStroke(mods, k, 0, app)
end

-- ------------------------------------------------------------ 形式の判定

local function detect(url)
  if not url or isPresenterURL(url) then return nil end
  if url:match("^https://docs%.google%.com/presentation/d/[^/]+/edit") then return "gslides" end
  if url:match("^https://www%.canva%.com/design/") then return "canva" end
  local port = tostring(M.voiceSlidesPort)
  if url:match("^http://127%.0%.0%.1:" .. port) or url:match("^http://localhost:" .. port) then return "voice-slides" end
  -- Egatari（.ega.html）と Marp の HTML は、どちらも p で発表者画面、f で全画面
  if url:match("%.html") or url:match("^file://") then return "html-pf" end
  return nil
end

-- ------------------------------------------------------------ 並べる

-- 聴衆の窓を target へ運ぶ（全画面になる前に）
local function placeAudience(win, target, test)
  if test then
    win:moveToUnit(hs.layout.right50, 0)
  else
    win:moveToScreen(target, false, true, 0)
    win:maximize(0)
  end
end

M.last = nil  -- 今の発表：{ audience=窓, presenter=窓, kind= }

local function placePresenter(win, test)
  if M.last then M.last.presenter = win end
  if not win then return say("発表者画面の窓が見つかりませんでした") end
  if test then
    win:moveToUnit(hs.layout.left50, 0)
  else
    win:moveToScreen(builtinScreen(), false, true, 0)
    win:maximize(0)
  end
end

-- ------------------------------------------------------------ 形式ごとの手順

local flows = {}

-- Egatari・Marp：p で発表者画面（別の窓）→ 聴衆の窓に戻って f で全画面
flows["html-pf"] = function(app, audience, target, test)
  closePresenterTabs()
  local before = windowIds(app)
  audience:focus()
  hs.timer.doAfter(0.3, function()
    key(app, {}, "p")
    waitNewWindow(app, before, 4, function(presenter)
      placePresenter(presenter, test)
      if test then return say("試し：右がスライド、左が発表者画面") end
      audience:focus()
      hs.timer.doAfter(0.4, function() key(app, {}, "f") end)
    end)
  end)
end

-- voice-slides：/presenter を新しい窓で開く。聴衆の窓は Chrome の全画面
flows["voice-slides"] = function(app, audience, target, test)
  closePresenterTabs()
  local before = windowIds(app)
  openChromeWindow(string.format("http://127.0.0.1:%d/presenter", M.voiceSlidesPort))
  waitNewWindow(app, before, 4, function(presenter)
    placePresenter(presenter, test)
    if test then return say("試し：右がスライド、左が発表者画面") end
    hs.timer.doAfter(0.4, function() audience:setFullScreen(true) end)
  end)
end

-- Google スライド：⌘↩ でその窓が発表（全画面）になり、s で発表者用の窓が開く【未確認】
flows["gslides"] = function(app, audience, target, test)
  audience:focus()
  hs.timer.doAfter(0.3, function()
    key(app, { "cmd" }, "return")
    hs.timer.doAfter(2.0, function()
      local before = windowIds(app)
      key(app, {}, "s")
      waitNewWindow(app, before, 5, function(presenter)
        placePresenter(presenter, test)
        if test then say("試し：発表者画面を左へ") end
      end)
    end)
  end)
end

-- Canva：発表者表示を始めるキーが無い。今は ⌥⌘P で全画面の発表だけ
flows["canva"] = function(app, audience, target, test)
  audience:focus()
  hs.timer.doAfter(0.3, function()
    key(app, { "alt", "cmd" }, "p")
    say("Canva：発表者表示はまだ手で開いてください")
  end)
end

-- ------------------------------------------------------------ 入口

local labels = {
  ["html-pf"] = "HTML", ["voice-slides"] = "voice-slides", gslides = "Google スライド", canva = "Canva",
}

function M.present(tab)
  local kind = detect(tab.url)
  if not separateTab(tab) then
    return say("スライドのタブを別の窓に移せませんでした（何もしていません）")
  end
  hs.timer.doAfter(0.5, function()
    local app = chromeApp()
    local audience = app and app:focusedWindow()
    log("url=" .. tostring(tab.url) .. " kind=" .. tostring(kind))
    if not audience or not frontIs(tab.url) then
      return say("スライドの窓を前に出せませんでした（キーは送っていません）")
    end
    local target = targetScreen()
    local test = (target == nil)
    M.last = { audience = audience, kind = kind }
    placeAudience(audience, target, test)
    hs.timer.doAfter(0.4, function() flows[kind](app, audience, target, test) end)
  end)
end

-- 発表をやめる：全画面を解き、発表者画面を閉じ、スライドの窓を手元の画面に戻す
function M.stop()
  local last = M.last
  if not last then return end
  M.last = nil
  local a = last.audience
  if a and a:isFullScreen() then
    a:focus()
    if last.kind == "voice-slides" then a:setFullScreen(false) else key(chromeApp(), {}, "escape") end
  end
  if last.presenter then last.presenter:close() end
  hs.timer.doAfter(1.0, function()
    if a and a:isFullScreen() then a:setFullScreen(false) end
    hs.timer.doAfter(1.0, function()
      if a then
        a:moveToScreen(builtinScreen(), false, true, 0)
        a:maximize(0)
      end
    end)
  end)
end

local function buildMenu()
  local menu = {}
  if M.last then
    table.insert(menu, { title = "■ 発表をやめる", fn = M.stop })
    table.insert(menu, { title = "-" })
  end
  table.insert(menu, { title = "発表するスライド", disabled = true })
  local n = 0
  for _, tab in ipairs(allTabs()) do
    local kind = detect(tab.url)
    if kind then
      n = n + 1
      local title = tab.title ~= "" and tab.title or tab.url
      -- 文字の途中で切らないように、バイトではなく文字の数で切る
      if utf8.len(title) and utf8.len(title) > 40 then title = title:sub(1, utf8.offset(title, 41) - 1) .. "…" end
      table.insert(menu, { title = "  " .. title .. "（" .. labels[kind] .. "）", fn = function() M.present(tab) end })
    end
  end
  if n == 0 then
    table.insert(menu, { title = "  Chrome に開いているスライドがありません", disabled = true })
  end
  table.insert(menu, { title = "-" })
  table.insert(menu, { title = "スライドを出すディスプレイ", disabled = true })
  local ext, current = externalScreens(), targetScreen()
  if #ext == 0 then
    table.insert(menu, { title = "  外のディスプレイなし（試し：左右に並べる）", disabled = true })
  end
  for _, s in ipairs(ext) do
    table.insert(menu, { title = "  " .. (s:name() or "ディスプレイ"), checked = (s:id() == current:id()),
      fn = function() M.targetId = s:id() end })
  end
  return menu
end

function M.start()
  -- メニューバーが混むと、ノッチの裏に隠れて見えなくなる。Hammerspoon の🔨を消して場所を空け、
  -- autosave の名前を付けて ⌘ を押しながら左へ動かせるようにする
  hs.menuIcon(false)
  M._menu = hs.menubar.new(true, "one-button-present")
  M._menu:setTitle("▶︎発表")
  M._menu:setMenu(buildMenu)
  log("ready: メニューバーの ▶︎ 発表")
end

return M
