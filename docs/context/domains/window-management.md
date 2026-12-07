# Window management

## AX bridge

`AXBridge` owns one AX observer per regular-activation-policy app and translates accessibility notifications into delegate callbacks (appeared, destroyed, managed focus, actual focused surface, moved/resized, title changed, minimized/deminimized). The CGWindowID comes from `_AXUIElementGetWindow` — private but long-stable, the standard approach for macOS tiling WMs.

Reliability measures, all load-bearing:

- AX destroy notifications are unreliable (destroyed elements lose CFEqual identity; some apps never send one), so a periodic reconcile pass reaps tracked windows absent from the window-server list on two consecutive passes. Notification destruction, app detach, and reconcile all remove windows through the same path and clear the window's reconcile state.
- Apps register with the AX server asynchronously after launch, so window discovery retries on a short schedule after each app launch. A newly reported window whose geometry is temporarily invalid gets one bounded retry chain tied to the same live app, AX element, and window id. After registration, AXBridge refreshes system focus only when that app is still frontmost. This covers activation arriving before window discovery without letting background discovery replace focus.
- `AXBridge` exposes checked frame reads and individual size and position writes.
  `WindowGeometryController` owns the complete operation and applies
  size–position–size before it verifies the resulting frame.

AX frame coordinates must be finite and integer-representable; width and height must also be positive. Invalid snapshots and move or resize updates are ignored, and invalid outgoing frames do not reach Accessibility. Layout arrangement validates every candidate before it changes window state, so one invalid frame leaves the whole workspace at its previous geometry. Floating move and resize dispatchers return an error instead of applying an invalid frame. IPC omits invalid client or monitor snapshots and reports an invalid cursor position instead of converting it to an integer.

## Classification

Every AXWindow is classified before management:

- normal-level resizable standard windows tile by default; standard windows above the normal WindowServer level, fixed-size standard windows, and dialogs (including system dialogs and floating panels) float by default; auxiliary windows are never managed.
- A window whose AXMain attribute is not settable is auxiliary (input-method candidate panels, picker HUDs, non-activating system surfaces).
- Unknown or missing subrole falls back to chrome heuristics: a title or close button means a real window; chromeless surfaces (autocomplete dropdowns, tooltips) stay invisible to window management. Their actual focus is still reported so the active border hides until focus returns to the managed parent.
- A failed AX size-capability query leaves a normal-level standard window tiled by default but border-ineligible. Missing WindowServer level information preserves the role and resize-capability default. Window rules can override each managed window's default placement.
- Border eligibility is narrower than management: only a standard window whose AX size is known to be settable can receive the active border. Dialogs, sheets, progress windows, popups, fixed-size windows, and windows with an unknown resize capability do not.

## Per-window state

`WindowState` keeps `targetFrame`, the logical tiled or floating destination,
separate from `observedFrame`, the last valid AX notification or readback.
Workspace stashing changes only the observed position. A horizontal match makes
the stash complete because macOS can clamp the requested vertical position to
keep an app-specific title-bar strip on screen. Floating user movement promotes
the observed frame to the target. Flags cover floating, pinned,
minimized, hidden (stashed), nativeFullscreen, and fakeFullscreen;
`floatFrame` remembers floating geometry across tile/float toggles. Public client
information reports the observed frame.

## Focus

- Focus the WM initiates and managed focus the OS reports share one bookkeeping path (focused window, workspace lastFocused, focused monitor, history, events). Actual system focus is tracked separately for active-border eligibility, including auxiliary surfaces that never enter `WindowState`.
- A new window is focused only when user-driven: its app is frontmost or nothing holds focus. Background spawns are managed but not focused. An appearance rule can select a workspace or monitor for the new window without changing existing windows on reload.
- An OS focus event for a window on a hidden workspace switches there only if a user gesture happened within the last few seconds, or `focus.allow_app_activation` is true; otherwise it is a focus steal and is ignored. A Finder window focused within one second of Vindu activating Finder for an empty workspace never switches.
- Focus history (bounded) picks the next window after closes and minimizes; `focuscurrentorlast` uses it too.
- `focus.follows_pointer = true` focuses from throttled mouse-move samples. This is best effort because focusing another app's window also activates that app and may raise it.

## Tiled frame enforcement

Tiled windows keep their assigned target. Each new target supersedes pending work
for that window. Vindu applies size–position–size, reads the AX frame after 150
ms, and establishes the target position when the result still differs by more
than four points. At 750 ms, a remaining mismatch gets one complete
size–position–size retry followed by a final readback after 150 ms. Move and
resize notifications during that operation update observed state but cannot
complete it. A failed operation keeps the tile target, reports the actual frame,
and suppresses repeated notifications for that unchanged result instead of
starting an unbounded loop. It does not center the rejected frame or change the
window to floating. A later layout, workspace, display, or user action can
submit a new intent. Destroy, minimize, native fullscreen, drag, and pause cancel
pending work. Floating windows promote external AX movement into their target
and observed frames.

## Native fullscreen

The green button moves a window onto its own Space. Detection combines an AXFullScreen poll gated on already-fullscreen windows, monitor-sized event frames, and a rate-limited poll that catches app-internal animated transitions; an `activeSpaceDidChange` sweep covers transitions that deliver no AX move event at all. While native-fullscreen the window leaves the tiled structures; on exit it is re-adopted and re-arranged or stashed.

## Active border

`WindowManager` selects at most one target: the actual focused surface must match the managed focused window, the window must be a resizable standard window, and it must be visible, unminimized, outside native and managed fullscreen, and not paused. `ui.focus_border.width = 0` also hides it. Focus on a dialog, sheet, progress window, popup, or other auxiliary surface removes the border. Auxiliary focus leaves managed focus on the parent; managed dialogs remain floating and border-ineligible.

`BorderController` passes only the target id and current style to `VinduBorderEngine`. The engine owns one hollow, noninteractive WindowServer surface. It reads target bounds from WindowServer events, follows move and resize transactions, joins the target Space, copies its level and sublevel, and orders immediately below it. The full configured gradient is drawn. The target's reported corner radius is authoritative; `ui.focus_border.fallback_corner_radius` is used when that capability is absent. `SLSWindowIteratorGetCornerRadii` returns an owned array despite its `Get` name, so the engine releases it once after reading the first radius; JankyBorders, rustyborders, paneru, and Dinky use the same ownership.

Every private symbol is resolved at runtime from the fixed SkyLight framework path. Notification registration and removal keep the engine context alive for the full callback lifetime. Invalid coordinates are never passed to WindowServer; the engine hides the border instead. Reported failures during normal operation disable only the border and emit one diagnostic. A successful config reload creates the engine again when it is disabled, so a transient WindowServer rejection does not need a daemon restart; there is no automatic retry, and a healthy engine is kept as is. If notification removal fails during teardown, the engine and loaded framework remain retained so late callbacks still have valid context. A private ABI change that preserves the symbol names can still affect the in-process daemon, so each supported macOS version needs live validation. There is no AppKit border fallback, polling loop, external border process, or direct SkyLight link.

## Pause

The pause action (default `option+shift+p`) suspends all enforcement: arrangement, stashing, and tile holding stop; the border hides; focus events stop switching workspaces; and runtime dispatchers other than pause, exit, and command execution return an error. Floating frames are still tracked so they stay where the user leaves them. Resume re-stashes hidden workspaces and re-arranges everything. Pause is a timeout, not a keyboard mode.

## Menu bar, onboarding, settings, and cheat sheet

A status item (hidden with `ui.menu_bar.enabled = false`) shows daemon presence, dims while paused, and offers pause or resume, Settings (`⌘,`), the keybinding sheet, opening the selected config file, and quit. `WindowPresentationController` switches `NSApp.activationPolicy` from `.accessory` to `.regular` only while Onboarding or Settings is open, returning to `.accessory` when all normal windows close. The sheet is a click-to-dismiss view rendered from the active typed bindings through `BindDisplay` in VinduCore. It uses macOS modifier symbols and plain action labels; digit runs collapse to `1...9`. It appears automatically after Vindu writes the first native config, and large configurations scroll inside the monitor bounds.

## Desktop bar

`DesktopBar` is an optional same-process AppKit bar, enabled with `ui.bar.enabled = true`. It creates one non-activating panel per monitor, joins all Spaces, and renders `ui.bar.left`, `center`, and `right` from `WindowManager` state rather than consuming public IPC. Side zones stay at their physical edges. The center zone stays at the display center even when the sides have different widths; it is hidden as a unit if it would collide with a side or notch.

The `menus` item shows the Apple menu and the menus of the app that owns the macOS menu bar. For other apps, Vindu reads their titles and the frames the system menu bar keeps for them through Accessibility, even while that menu bar is hidden. It reads them again when the owner or its focused surface changes. Each title sits over its system frame, and a leading `menus` item starts the left zone at the first frame. The item appears only on the display whose menu bar the owner uses. A click presses the system title, so the app opens its own dropdown below it, with the same items, icons, and option-key alternates. While a dropdown is open, Vindu polls the selected title every 50 ms to highlight it, switches dropdowns when the pointer moves onto another title, and closes the open dropdown when its title is clicked. Every Accessibility call to the owner has a 0.5 s timeout. When Vindu itself owns the menu bar (such as Settings or Onboarding), `DesktopBarMenuBar` reads `NSApp.mainMenu` directly in-process with intrinsic title widths and pops up the matching `NSMenu` on click instead of calling Accessibility on its own process.

Workspace items are AppKit buttons with accessibility labels and dispatch the switch path for their monitor. With `ui.bar.workspaces.app_icon`, each pill draws the app icon of its workspace's representative window beneath the label, at the configured opacity and scale, and adds the app name to its accessibility value. The representative window is the last-focused window while the workspace still counts it, otherwise the first window. `DesktopBar` keeps one icon per process for the apps in the current snapshot, because reading a fresh `NSRunningApplication.icon` costs about 0.25 ms on each render. Top bars draw at the physical display top so they can occupy the hidden-menu-bar strip; layout reserves only the overlap with the monitor's usable frame. While the macOS menu bar is hidden on a display, a top bar sits one level above `kCGStatusWindowLevel` so clicks reach Vindu instead of triggering `MenuBarAgent`'s strip-tap reveal, and drops to `.floating` whenever the macOS menu bar is revealed. Fonts, spacing, padding, workspace pills, app icons, and SF Symbol icons scale from the resolved bar height.

OS listeners and polling run only for built-ins present in any zone. Bar refreshes coalesce onto the next main-queue turn, and the date timer aligns to minutes. Optional weather uses configured coordinates with Open-Meteo, a 64 KiB response cap, cancellation, and a last-valid-value cache. A failed refresh hides the weather item once the last successful value is two refresh intervals old.

Custom `plugin:<id>` items run outside rendering through either direct argv or explicit shell commands. Runs use a short-lived process group, bounded output and timeout, one active run per plugin, and one coalesced pending rerun. At most 16 plugins can be configured, which bounds concurrent plugin processes. Reconfiguration terminates replaced groups and starts the new run at once, so a replaced run can overlap its successor for up to the 150 ms termination grace period; shutdown waits for the child to be reaped and both pipes to drain. Plugins receive an allowlisted base environment, socket and event context, plus only their configured environment additions. Failed runs keep the last valid value; empty or hidden output removes the item until a later valid value. Stderr is drained but not logged by default.
