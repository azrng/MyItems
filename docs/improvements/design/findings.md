# Findings: UI/UX 评审（flutter-improve-design 目录 + 补充视觉/动效评审）

> 评审日期：2026-10-17。评审对象：暖仓 WarmPantry（lib/，Flutter + Material 3 + Riverpod + go_router + drift）。
> 用户选择：全部 22 项都写落地计划。计划位于 `docs/improvements/design/plans/`，每份自包含，可在零上下文的新会话中执行。

## 目录规则命中（flutter-improve-design DETAILS.md）

**1. Show what's new after an update**

after an update, users open the app and nothing tells them what's new. The bug you fixed and the feature they asked for go unnoticed. Show them as a list on first open after an update, and the user who reported that bug or asked for that feature knows you listened.

Link: https://flutterpro.design/details/md/in-app-changelog

**2. Don't let the system navigation bar cover the bottom of scrollable lists**

the last item of scrollable lists gets obscured by the system navigation bar. Leave space as tall as that bar at the end of the list so the last item has a breathing room against the bar.

Link: https://flutterpro.design/details/md/safe-area-replacement

**3. Make horizontal lists feel scrollable**

a horizontal scrollable list might not always signal that it's scrollable. Especially when the visible content just fits the view and no item is cut in half. Fading the edge hints users that there's more and they can scroll it.

Link: https://flutterpro.design/details/md/shader-mask

**4. Match text selection to your app's colors**

`MaterialApp` applies default tinted colors for text selection in inputs. Match them to your brand colors instead.

Link: https://flutterpro.design/details/md/selection-color

**5. Reschedule notifications when the timezone changes**

when user flies to another country or the clocks shift for daylight saving, their 9 AM reminder fires at 7 AM. Reschedule notifications on timezone change so reminders keep landing at the time they picked.

Link: https://flutterpro.design/details/md/timezone-change

**6. Add haptic feedback to key moments**

the app feels flat when taps and results happen in silence. A subtle haptic vibration on a tab switch, a successful submit or an error makes the app feel responsive in the hand.

Link: https://flutterpro.design/details/md/haptic-feedback

**7. Use tabular figures for changing numbers**

digits have different widths in most fonts, so a timer or counter jumps around as it changes. Tabular figures make every digit the same width: numbers stay still and line up.

Link: https://flutterpro.design/details/md/tabular-figures

**8. Scroll to top when the current bottom nav item is tapped again**

tapping the bottom nav bar item you're already on should scroll that page to the top. It's muscle memory for native app users, so they'll expect it from your apps too.

Link: https://flutterpro.design/details/md/bottom-nav-reselect

**9. Show the app version in settings**

when a user reports a bug, the first question is which version they're on, and the app has no place to answer it.

Link: https://flutterpro.design/details/md/show-app-version

**10. Limit text scaling so layouts don't break**

some users increase their device's text size for accessibility, and at high scales layouts overflow and break. After the fix, run the app at the capped scale yourself to confirm nothing breaks.

Link: https://flutterpro.design/details/md/text-scale-factor

**11. Let horizontal lists reach the screen edges**

when the page's scrollable has horizontal padding, horizontal lists inside get clipped at the edges instead of sliding past them. The list should reach the edges and carry its own padding.

Link: https://flutterpro.design/details/md/horizontal-list-padding

**12. Dismiss the keyboard before opening a modal**

opening a modal while a text field is focused brings the keyboard back when the modal closes, even though the user was done typing. Unfocus before opening and it stays away.

Link: https://flutterpro.design/details/md/unfocus-before-modal

**13. Don't use mobile page transitions on web and desktop**

web and desktop are click and open. Mobile slide and zoom transitions between pages look cheap there, so pages should switch with no transition.

Link: https://flutterpro.design/details/md/web-page-transitions

**14. Scroll the tapped tab fully into view**

in a tab bar, when the user taps a tab that's only half visible, it should scroll fully into view.

Link: https://flutterpro.design/details/md/tab-visibility

**15. Show scrollbars on vertical scrollables**

a scrollbar shows the user where they are in the list and how much is left.

Link: https://flutterpro.design/details/md/scrollbars

**16. Make bottom sheets smooth and draggable**

Material's `showModalBottomSheet` opens and closes with a mechanical, soulless motion. Bottom sheets should respond to drags smoothly.

Link: https://flutterpro.design/details/md/smooth-draggable-bottom-sheets

**17. Show a friendly view when a widget breaks**

when a widget fails to build, users see an empty grey box in release. Show a friendly "Something went wrong" in the app's own colors instead.

Link: https://flutterpro.design/details/md/friendly-error-view

**18. Format numbers for user's locale**

a raw `1234567` is hard to read. Users expect numbers the way their region writes them: `1,234,567` in the US, `1.234.567` in the Germany. Every count, price and big number should be displayed that way.

Link: https://flutterpro.design/details/md/format-numbers-for-humans

## 补充发现（对照 design-system.yaml v2.1 原型与 flutter-motion 技能）

**19. 主题 token 落后于 v2.1 原型，对比度差距被带进 App**

ColorScheme 里 `onPrimary` 仍是旧奶油白（陶土橙底上仅 2.87:1，v2.1 已改深棕 4.9:1）；`onPrimaryContainer`、`inkFaint`、`goldTextOnSoft` 同样是 v2.0 旧值，tag/天数/占位文字达不到新定的 AA 线。改 4 组色值即可与原型完全对齐。

**20. FAB、余量条、周柱状图仍是渐变，与 v2.1「平面填充」冲突**

中央 FAB 仍是双色渐变加重投影（注释也写着旧口径），余量 Meter 是 accent→gold 横向渐变，周柱状图冷/热柱都是渐变。改纯色 + 按效期分档纯色，并顺带把阴影降到 v2.1 的轻量档。

**21. 周柱状图数字变化没有动效，reduced-motion 未接入**

数据变化时柱高瞬间跳变，缺少「变化被感知」的过渡；同时全 App 动画没有响应系统「减弱动态效果」（design-system animation.reduced_motion 明确要求）。用隐式动画给柱高一条 350–500ms 的过渡曲线，并在减弱动态时直接呈现终值。

**22. 空态视觉弱于原型**

现在的空态是裸 emoji 文字 + 标题 + 按钮，原型 v2.1 是「56px 软底圆托 emoji + 标题 + 原因 + 主按钮」。补一个软底圆托就能把 7 个列表页的空态一起拉齐到商业观感。

## 执行顺序建议（依赖关系）

1. 先执行 19（主题 token）——多条计划的色值以它为前提
2. 4 / 13 / 15 / 10（主题层四件套，互不依赖可并行）
3. 20 / 21 / 22（共享 Widget 层）
4. 2 / 11 / 3 / 7 / 14 / 8 / 6 / 16 / 12 / 17 / 9 / 18（页面与组件行为层）
5. 1 / 5（需要新增依赖 package_info_plus / pub_semver，且动 settings 表，放最后）
