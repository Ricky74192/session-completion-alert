# 对话完成提醒（Session completion alert）

对话任务结束时弹出毛玻璃桌面提示；窗口最小化时，在底部任务栏的 DeepSeek Harness 应用图标右上角显示一个与 DeepSeek 主题色一致的蓝色小圆点。窗口恢复后圆点自动消失。

![任务栏图标上的蓝色小圆点](docs/taskbar-dot.png)

![对话完成提醒弹窗](docs/completion-popup.png)

## 结构

- `index.js`：Host 半。监听已提交的 `turn/end`（只统计 `reason.kind === 'completed'` 且非 subagent 的会话），把完成队列交给原生 helper。
- `src/alert-service.js`：完成计数、去重、弹窗队列与状态机。窗口可见时只弹提示，不计入任务栏圆点；窗口最小化期间完成的会话按会话 id 去重计数，窗口恢复时清零。
- `src/tray-helper.js`：启动/守护 `tray-helper.ps1`，通过 `%LOCALAPPDATA%\dsh-session-completion-alert\state.json` 与 `status.json` 交换状态。
- `src/tray-helper.ps1`：Windows PowerShell + WinForms 原生 helper。通过 `ITaskbarList3.SetOverlayIcon` 把蓝色小圆点直接叠加到 DSH 的任务栏应用图标上；弹窗显示前截取屏幕背景并做可分离模糊，显示期间每 140ms 重新截取同一区域并重绘背景（弹窗自身使用 `WDA_EXCLUDEFROMCAPTURE` 排除在截图之外，避免自捕获）；再叠加半透明渐变暗色层、细微噪点和顶部高光，形成动态毛玻璃卡片；点击弹窗会恢复并前置 DSH 主窗口。
- `src/route.js`：`/dsh-session-completion-alert/api` 状态与安装后冒烟检查路由（`status` / `test` / `clear`）。

## 验证

```powershell
node --check plugins/session-completion-alert/index.js
node --check plugins/session-completion-alert/src/alert-service.js
node --check plugins/session-completion-alert/src/tray-helper.js
node --check plugins/session-completion-alert/src/route.js
node plugins/session-completion-alert/test/host-smoke.cjs
```

活体验收：POST `/dsh-session-completion-alert/api` `{"action":"test","count":1,"title":"测试对话"}`，应看到右下角弹窗；最小化 DSH 窗口后应看到任务栏应用图标右上角 DeepSeek 蓝（`rgb(65, 118, 230)`）小圆点，恢复窗口后圆点消失。

## 范围

仅 Windows 桌面版。任务栏小圆点通过 Windows 的 `ITaskbarList3::SetOverlayIcon` 直接绑定到 DSH 的应用按钮，由系统绘制在任务栏图标上；它不是独立浮窗，任务栏重排、DPI 变化和窗口最小化都会跟随应用图标。毛玻璃弹窗使用屏幕背景的动态截取与模糊重绘（约 7 fps），背景内容变化时弹窗纹理同步变化；为避免截取到自身，弹窗设置了 `WDA_EXCLUDEFROMCAPTURE`，因此系统截图/录屏不会包含这层弹窗，但屏幕上正常可见。窗口隐藏到系统托盘时任务栏按钮不存在，此时不显示小圆点；窗口最小化到任务栏时正常显示。
