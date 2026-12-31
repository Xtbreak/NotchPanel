import AppKit

/// 保留首条实际选中的位置，包括它为了避开指针而产生的偏移。
struct NotchReminderAnchor {
    private var batchID: UUID?
    private var screen: CGDirectDisplayID?
    private var layout: NotchReminderPlacement?
    private var target: CGRect?

    func display(for batch: UUID) -> CGDirectDisplayID? {
        batchID == batch ? screen : nil
    }

    mutating func resolve(batch: UUID, display: CGDirectDisplayID?, placement: NotchReminderPlacement,
                          pointer: CGPoint) -> CGRect? {
        let continuing = batchID == batch && screen == display
        if continuing && layout == placement { return target }
        let keep = continuing && layout?.geometry == placement.geometry &&
            layout?.visibleFrame == placement.visibleFrame && layout?.workspace == placement.workspace
        target = placement.floatingFrame(avoiding: pointer, keeping: keep ? target : nil)
        batchID = batch
        screen = display
        layout = placement
        return target
    }
}

/// 只在提醒、可用区域或工作台位置发生变化时重新选位，不跟着指针移动。
struct NotchReminderPlacement: Equatable {
    let geometry: NotchGeometrySnapshot
    let visibleFrame: CGRect
    let workspace: CGRect?
    let size: CGSize

    /// 同屏安全区放不下两个窗口才使用工作台内嵌条。指针位置不能单独触发内嵌。
    func floatingFrame(avoiding pointer: CGPoint, keeping previous: CGRect? = nil) -> CGRect? {
        let target = frame(avoiding: pointer, keeping: previous)
        if let workspace, workspace.intersects(geometry.screenFrame), workspace.intersects(target) {
            return nil
        }
        return target
    }

    func frame(avoiding pointer: CGPoint, keeping previous: CGRect? = nil) -> CGRect {
        let gap = NotchGeometrySnapshot.belowNotchGap
        let screen = geometry.screenFrame
        let visible = screen.intersection(visibleFrame)
        let safe = visible.isEmpty ? screen : visible
        let top = min(geometry.collapsedBarFrame.minY, safe.maxY) - gap
        let area = CGRect(x: safe.minX + 12, y: safe.minY + gap,
                          width: max(1, safe.width - 24), height: max(1, top - safe.minY - gap))
        let w = min(size.width, area.width)
        let h = min(size.height, area.height)
        let occupied = workspace.flatMap { screen.intersects($0) ? $0 : nil }
        let center = occupied?.midX ?? geometry.collapsedBarFrame.midX

        func proposed(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: min(max(round(x), area.minX), area.maxX - w),
                   y: min(max(floor(y), area.minY), area.maxY - h),
                   width: w, height: h)
        }
        let desiredY = occupied.map { $0.minY - gap } ?? top
        let main = proposed(center - w * 0.5, desiredY - h)
        func clearsWorkspace(_ rect: CGRect, spacing: CGFloat) -> Bool {
            guard let occupied else { return true }
            return !occupied.intersects(rect.insetBy(dx: -spacing, dy: -spacing))
        }
        func avoidsPointer(_ rect: CGRect) -> Bool {
            !rect.insetBy(dx: -gap, dy: -gap).contains(pointer)
        }
        if let previous {
            // 遇到两行标题时仍固定顶边、水平居中，放不下才重新选位。
            let pinned = CGRect(x: previous.midX - w / 2, y: previous.maxY - h, width: w, height: h)
            if area.contains(pinned), clearsWorkspace(pinned, spacing: gap) { return pinned }
        }
        if clearsWorkspace(main, spacing: gap), avoidsPointer(main) { return main }

        var candidates = [main]
        if let occupied, !clearsWorkspace(main, spacing: gap) {
            candidates.append(proposed(occupied.maxX + gap, top - h))
            candidates.append(proposed(occupied.minX - gap - w, top - h))
        }
        for pinned in candidates where !avoidsPointer(pinned) {
            candidates.append(proposed(pinned.minX, pointer.y - gap - h - 1))
            candidates.append(proposed(pointer.x + gap + 1, pinned.minY))
            candidates.append(proposed(pointer.x - gap - w - 1, pinned.minY))
            candidates.append(proposed(pinned.minX, pointer.y + gap + 1))
        }
        // 覆盖带侧边 Dock、余量不足 6pt 等边界；四角都相交才确实没有可用位置。
        for x in [area.minX, area.maxX - w] {
            for y in [area.minY, area.maxY - h] {
                candidates.append(CGRect(x: x, y: y, width: w, height: h))
            }
        }

        let spaced = candidates.filter { clearsWorkspace($0, spacing: gap) }
        if let target = spaced.first(where: avoidsPointer) { return target }
        let clear = candidates.filter { clearsWorkspace($0, spacing: 0) }
        if clear.isEmpty { return candidates.first(where: avoidsPointer) ?? main }
        return clear.first(where: avoidsPointer) ?? clear.first(where: { !$0.contains(pointer) })
            ?? spaced.first ?? clear[0]
    }
}

extension NonActivatingPanel {
    /// 转交内嵌条时立即撤下外浮窗，不保留同时可见或可操作的两个副本。
    func withdrawReminder() {
        ignoresMouseEvents = true
        contentView?.setAccessibilityHidden(true)
        orderOut(nil)
        alphaValue = 0
    }

    /// 屏幕切换时直接在目标位置淡入。收起期间立即从命中测试和辅助功能树退场。
    func showReminder(at target: CGRect?) {
        let opening = target != nil
        let moving = target.map { $0 != frame } ?? false
        if opening {
            guard !isVisible || ignoresMouseEvents || moving else { return }
            if isVisible, !ignoresMouseEvents, let target, target.maxY == frame.maxY, target.midX == frame.midX {
                setFrame(target, display: true)
                return
            }
            if moving || !isVisible { alphaValue = 0 }
            if moving, let target { setFrame(target, display: false) }
            if !isVisible { orderFrontRegardless() }
        } else if !isVisible || ignoresMouseEvents {
            return
        }
        ignoresMouseEvents = !opening
        contentView?.setAccessibilityHidden(!opening)
        // 所有屏幕休眠时 AppKit 会暂停窗口动画，直接完成交接，避免依赖停滞的回调。
        guard NSScreen.screens.contains(where: { CGDisplayIsActive($0.notchDisplayID) != 0 }) else {
            alphaValue = opening ? 1 : 0
            if !opening { orderOut(nil) }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NotchMotion.fastDuration
            context.timingFunction = .init(name: .easeOut)
            animator().alphaValue = opening ? 1 : 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard !opening, let self, self.ignoresMouseEvents, self.alphaValue == 0 else { return }
                self.orderOut(nil)
            }
        }
    }
}
