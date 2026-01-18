//
//  AppTextStyle.swift
//  Atlas
//
//  What this file is:
//  - Responsive text style modifiers that ensure text never clips or overlaps across device sizes.
//
//  Where it's used:
//  - Applied to Text views in cards, pills, rows, and headers across the app.
//
//  Key concepts:
//  - Uses lineLimit + minimumScaleFactor to gracefully truncate or shrink text.
//  - Uses fixedSize(horizontal: false, vertical: true) for wrapping text.
//  - Uses layoutPriority to control which elements compress first in HStacks.
//
//  Safe to change:
//  - Scale factors, line limits, and truncation modes to tune the visual balance.
//
//  NOT safe to change:
//  - Removing modifiers without testing on small devices; text may overflow or clip.
//
//  DEV MAP:
//  - See: DEV_MAP.md → E) Design System / UI Consistency
//

import SwiftUI

// MARK: - Responsive Text Modifiers

extension View {
    /// Primary title style: single line, scales down slightly, truncates with ellipsis.
    /// Use for: card titles, routine names, exercise names in headers.
    func responsiveTitle() -> some View {
        self
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .truncationMode(.tail)
    }

    /// Secondary label style: up to 2 lines, wraps vertically, no horizontal expansion.
    /// Use for: descriptions, subtitles, coaching tips that can wrap.
    func responsiveSecondary() -> some View {
        self
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .truncationMode(.tail)
    }

    /// Body text that wraps freely: no line limit, wraps vertically.
    /// Use for: long-form text like technique tips, AI summaries.
    func responsiveBody() -> some View {
        self
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Numeric value style: single line, scales down more aggressively, monospaced.
    /// Use for: weights, reps, stats numbers that should never wrap.
    func responsiveNumeric() -> some View {
        self
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .truncationMode(.tail)
            .monospacedDigit()
    }

    /// Pill/button label style: single line, moderate scaling.
    /// Use for: button text, pill labels.
    func responsivePill() -> some View {
        self
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .truncationMode(.tail)
    }

    /// Caption/footnote style: single line, scales slightly.
    /// Use for: timestamps, secondary info, status text.
    func responsiveCaption() -> some View {
        self
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .truncationMode(.tail)
    }

    /// Tag/chip style: single line, no scaling (truncate only).
    /// Use for: muscle tags, category labels.
    func responsiveTag() -> some View {
        self
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

// MARK: - Layout Priority Modifiers

extension View {
    /// Gives this view higher priority in HStack layout compression.
    /// The view with higher priority will compress last.
    func compressLast() -> some View {
        self.layoutPriority(1)
    }

    /// Gives this view lower priority in HStack layout compression.
    /// The view with lower priority will compress first.
    func compressFirst() -> some View {
        self.layoutPriority(0)
    }
}

// MARK: - Flexible Frame Helpers

extension View {
    /// Flexible container that expands to fill available width with leading alignment.
    /// Use instead of fixed frames to allow text to breathe.
    func flexibleLeading() -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Flexible container that expands to fill available width with center alignment.
    func flexibleCenter() -> some View {
        self.frame(maxWidth: .infinity, alignment: .center)
    }

    /// Flexible container that expands to fill available width with trailing alignment.
    func flexibleTrailing() -> some View {
        self.frame(maxWidth: .infinity, alignment: .trailing)
    }
}

// MARK: - Dynamic Type Safety

extension View {
    /// Limits Dynamic Type scaling for compact UI elements.
    /// Use sparingly on micro UI elements like pill labels or tight cards.
    @ViewBuilder
    func limitDynamicType(to upperBound: DynamicTypeSize = .xxxLarge) -> some View {
        if #available(iOS 15.0, *) {
            self.dynamicTypeSize(...upperBound)
        } else {
            self
        }
    }
}

// MARK: - Icon/Image Helpers

extension View {
    /// Allows SF Symbol icons to shrink gracefully in tight spaces.
    /// minSize is the smallest the icon should become.
    func flexibleShrink(minSize: CGFloat = 12) -> some View {
        self.minimumScaleFactor(minSize / 20)
    }
}
