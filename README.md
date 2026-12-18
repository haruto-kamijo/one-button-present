# one-button-present

Mac のメニューバーの「▶︎発表」から、Chrome に開いているスライドを選ぶだけで発表の形にする Hammerspoon のスクリプトです。

- スライド（聴衆側）は、選んだ外のディスプレイで全画面
- 発表者画面は、手元の内蔵ディスプレイで最大化
- 「■ 発表をやめる」で元に戻す
- 外のディスプレイが無いときは「試し」として、同じ画面の右半分にスライド、左半分に発表者画面を並べる

記事：https://qiita.com/haruto-kamijo/items/0d088a79db1699c63bff

## 対応している形式

| 形式 | 状態 |
|---|---|
| Egatari（.ega.html） | 学会の発表で使って動いた |
| Marp の HTML | Egatari と同じ手順（p で発表者画面、f で全画面）。未確認 |
| voice-slides（127.0.0.1:8766） | 未確認 |
| Google スライド | ⌘↩ → s。未確認 |
| Canva | 発表者表示を始めるキーが無いので、全画面の発表だけ |

Keynote・PowerPoint には、まだ対応していません。

## 使い方

1. [Hammerspoon](https://www.hammerspoon.org/) を入れ、アクセシビリティの許可を出す
2. このリポジトリを `~/one-button-present` に置く
3. `~/.hammerspoon/init.lua` に次を書いて、Hammerspoon の設定を読み直す

```lua
package.path = package.path .. ";" .. os.getenv("HOME") .. "/one-button-present/?.lua"
require("one_button_present").start()
```

ブラウザは Chrome を前提にしています。

## 気をつけること

- スライドのタブは、同じ URL を新しい窓で開き直してから元のタブを閉じます（読み込み直しになります）。Chrome の AppleScript の「タブを窓へ移す」は、移した先が空のタブになり元のタブが消えるため使っていません
- Hammerspoon のメニューバーの🔨は消します（メニューバーが混むと、ノッチの裏に隠れて見えなくなるため）
