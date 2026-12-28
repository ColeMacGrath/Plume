import SwiftUI

/// The three strands of the app icon as a native drawing.
///
/// The outlines follow `Resources/Plume.icon` within two of its 1024 points. The icon remains the original.
nonisolated enum Feather {
    /// The strands from back to front, in the icon’s 1024 points.
    static var marks: [SketchMark] {
        [
            strand(
                """
                766 87 m 784 98 753 167 745 182 c 696 272 588 310 543 400 c 487 511 575 606 552 692 c 537 \
                748 472 771 422 786 c 407 791 387 793 376 804 c 355 824 339 920 314 947 c 303 947 297 942 \
                288 938 c 295 913 307 889 316 864 c 323 846 329 825 337 807 c 342 796 351 791 357 782 c 371 \
                760 377 701 375 675 c 365 558 266 448 317 328 c 366 209 538 182 646 143 c 670 134 694 124 \
                717 112 c 732 105 750 91 766 87 c h
                """, .ocean),
            strand(
                """
                768 86 m 764 97 725 134 715 148 c 682 190 660 238 653 291 c 649 327 651 363 656 400 c 665 \
                461 701 561 660 615 c 616 673 468 697 400 751 c 390 759 378 768 372 779 c 366 789 370 797 \
                369 808 c 368 831 344 882 334 905 c 326 926 318 966 289 938 c 288 915 334 833 339 799 c 344 \
                758 287 730 327 661 c 364 596 437 567 465 491 c 499 397 470 292 525 201 c 562 140 628 104 \
                696 89 c 716 85 749 75 768 86 c h
                """, .violet),
            strand(
                """
                768 87 m 774 99 755 189 753 210 c 744 287 749 381 692 440 c 622 514 500 517 439 604 c 410 \
                646 413 696 400 744 c 395 763 383 775 375 793 c 364 818 357 847 347 873 c 342 887 325 941 \
                313 947 c 305 950 295 943 289 938 c 288 910 347 813 342 779 c 340 764 329 749 322 736 c 282 \
                667 208 567 263 487 c 318 405 493 370 579 290 c 628 245 659 184 704 134 c 718 119 747 89 768 \
                87 c h
                """, .ember),
        ]
    }

    /// The feather at a chosen size, held at one of its points.
    ///
    /// - Parameters:
    ///   - x: The horizontal position of the held point.
    ///   - y: The vertical position of the held point.
    ///   - hold: The held point in the icon’s own coordinates.
    ///   - degrees: The clockwise rotation about the held point.
    ///   - scale: The size compared to the icon’s 1024 points.
    /// - Returns: The marks from back to front.
    static func held(
        x: CGFloat, y: CGFloat, at hold: CGPoint = CGPoint(x: 528, y: 511), turned degrees: Double = 0, scale: CGFloat
    ) -> [SketchMark] {
        marks.placed(-hold.x, -hold.y).placed(x, y, turned: degrees, scale: scale)
    }

    private static func strand(_ outline: String, _ blend: SketchBlend) -> SketchMark {
        SketchMark(
            path: Path(outline: outline), fill: .blend(blend), stroke: .faint, width: 7)
    }
}
