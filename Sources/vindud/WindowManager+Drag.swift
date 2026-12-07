import AppKit
import VinduCore

extension WindowManager {
    enum DragSession {
        case bindingMove(id: WindowID, startPoint: CGPoint, startFrame: CGRect, lastSwapTarget: WindowID?)
        case bindingResize(id: WindowID, startPoint: CGPoint, startFrame: CGRect, lastPoint: CGPoint)
        /// Native drags engage only once the window actually moves or resizes, so
        /// clicks and in-window drags (text selection) never trigger re-tiling.
        case nativePending(id: WindowID, startFrame: CGRect)
        case nativeMoving(id: WindowID, startFrame: CGRect, lastSwapTarget: WindowID?)
        case nativeResizing(id: WindowID, startFrame: CGRect)

        var id: WindowID {
            switch self {
            case .bindingMove(let id, _, _, _),
                 .bindingResize(let id, _, _, _),
                 .nativePending(let id, _),
                 .nativeMoving(let id, _, _),
                 .nativeResizing(let id, _):
                return id
            }
        }

        var lastSwapTarget: WindowID? {
            switch self {
            case .bindingMove(_, _, _, let target), .nativeMoving(_, _, let target):
                return target
            case .bindingResize, .nativePending, .nativeResizing:
                return nil
            }
        }

        mutating func setLastSwapTarget(_ target: WindowID?) {
            switch self {
            case .bindingMove(let id, let startPoint, let startFrame, _):
                self = .bindingMove(id: id, startPoint: startPoint, startFrame: startFrame,
                                    lastSwapTarget: target)
            case .nativeMoving(let id, let startFrame, _):
                self = .nativeMoving(id: id, startFrame: startFrame, lastSwapTarget: target)
            case .bindingResize, .nativePending, .nativeResizing:
                break
            }
        }
    }

    func handleDrag(drag kind: PointerDrag, point: CGPoint, phase: HotkeyTap.DragPhase) {
        switch phase {
        case .began:
            guard let id = bridge.windowID(at: point), let state = windows[id] else { return }
            geometry.cancel(id)
            if kind == .resize {
                drag = .bindingResize(id: id, startPoint: point, startFrame: state.targetFrame,
                                      lastPoint: point)
            } else {
                drag = .bindingMove(id: id, startPoint: point, startFrame: state.targetFrame,
                                    lastSwapTarget: nil)
            }
            focusWindow(id)
        case .moved:
            guard let session = drag else { return }
            let now = CFAbsoluteTimeGetCurrent()
            switch session {
            case .bindingMove(let id, let startPoint, let startFrame, _):
                guard let state = windows[id], now - lastDragApply > 0.02 else { return }
                lastDragApply = now
                var frame = startFrame
                frame.origin.x += point.x - startPoint.x
                frame.origin.y += point.y - startPoint.y
                if state.floating {
                    applyFloatingFrame(state, frame)
                } else {
                    guard isValidWindowFrame(frame) else { return }
                    state.targetFrame = frame
                    geometry.submitFrame(frame, for: id)
                    liveSwapDuringDrag(at: point)
                }
            case .bindingResize(let id, let startPoint, let startFrame, let lastPoint):
                guard let state = windows[id], now - lastDragApply > 0.02 else { return }
                lastDragApply = now
                if state.floating {
                    var frame = startFrame
                    frame.size.width = max(120, frame.width + point.x - startPoint.x)
                    frame.size.height = max(90, frame.height + point.y - startPoint.y)
                    applyFloatingFrame(state, frame)
                } else {
                    let ddx = point.x - lastPoint.x
                    let ddy = point.y - lastPoint.y
                    drag = .bindingResize(id: id, startPoint: startPoint, startFrame: startFrame,
                                          lastPoint: point)
                    resizeTiledBy(id, dx: ddx, dy: ddy)
                    arrange(workspace(forID: state.workspace))
                }
            case .nativePending, .nativeMoving, .nativeResizing:
                return
            }
        case .ended:
            finishDrag(at: point)
        }
    }

    /// Native (unbound) left drags: a tiled window dragged by its title bar
    /// re-tiles like a configured pointer drag instead of fighting the layout.
    func handleRawLeftMouse(_ point: CGPoint, _ phase: HotkeyTap.DragPhase) {
        switch phase {
        case .began:
            guard drag == nil,
                  let id = bridge.windowID(at: point),
                  let state = windows[id], !state.floating, !state.hidden,
                  !state.minimized else { return }
            drag = .nativePending(id: id, startFrame: state.targetFrame)
        case .moved:
            guard case .nativeMoving = drag else { return }
            liveSwapDuringDrag(at: point)
        case .ended:
            switch drag {
            case .nativePending:
                drag = nil
            case .nativeMoving, .nativeResizing:
                finishDrag(at: point)
            case .bindingMove, .bindingResize, nil:
                break
            }
        }
    }

    /// While a tiled window is dragged, swap it with whichever tile the cursor
    /// enters; the rest of the workspace re-flows around it live.
    func liveSwapDuringDrag(at point: CGPoint) {
        guard var session = drag, let state = windows[session.id], !state.floating else { return }
        let ws = workspace(forID: state.workspace)
        if let last = session.lastSwapTarget,
           !(windows[last]?.targetFrame.contains(point) ?? false) {
            session.setLastSwapTarget(nil)
            drag = session
        }
        let target = ws.tiled.first { other in
            other != session.id
                && other != session.lastSwapTarget
                && windows[other]?.minimized != true
                && windows[other]?.hidden != true
                && (windows[other]?.targetFrame.contains(point) ?? false)
        }
        guard let target else { return }
        ws.swapTiled(session.id, target)
        session.setLastSwapTarget(target)
        drag = session
        arrange(ws, excluding: session.id)
    }

    func finishDrag(at point: CGPoint) {
        guard let session = drag else { return }
        drag = nil
        guard let state = windows[session.id] else {
            return
        }
        if state.floating {
            state.floatFrame = state.targetFrame
            return
        }
        if case .nativeResizing(_, let startFrame) = session {
            // Native edge-resize of a tiled window: adopt the user's size
            // intent into the split ratios, then snap everything to the grid.
            let current = state.observedFrame
            resizeTiledBy(session.id,
                          dx: current.width - startFrame.width,
                          dy: current.height - startFrame.height)
            arrange(workspace(forID: state.workspace))
            return
        }
        let ws = workspace(forID: state.workspace)
        if let m = monitorMgr.containing(point), m.id != ws.monitor {
            // Dropped on another monitor → join its visible workspace, tiled.
            _ = moveWindowToWorkspace(session.id, target: .id(activeWS[m.id] ?? 1), silent: true)
            focusedMonitorID = m.id
            focusWindow(session.id)
        } else {
            arrange(ws)
        }
    }
}
