import AppKit

/// Translates Chromium's names for the parts of a page into the Mac's accessibility roles.
nonisolated enum PageRole {
    private static let roles: [String: NSAccessibility.Role] = [
        "button": .button, "toggleButton": .button, "disclosureTriangle": .disclosureTriangle,
        "popUpButton": .popUpButton, "comboBoxSelect": .popUpButton, "comboBoxMenuButton": .comboBox,
        "comboBoxGrouping": .comboBox, "textFieldWithComboBox": .comboBox, "link": .link, "docBackLink": .link,
        "checkBox": .checkBox, "switch": .checkBox, "radioButton": .radioButton, "tab": .radioButton,
        "radioGroup": .radioGroup, "tabList": .tabGroup, "textField": .textField, "searchBox": .textField,
        "slider": .slider, "spinButton": .incrementor, "progressIndicator": .progressIndicator,
        "meter": .levelIndicator, "staticText": .staticText, "time": .group,
        "image": .image, "svgRoot": .image, "canvas": .image, "graphicsSymbol": .image, "list": .list,
        "listBox": .list, "descriptionList": .list, "listBoxOption": .staticText, "table": .table, "grid": .table,
        "treeGrid": .table, "row": .row, "cell": .cell, "gridCell": .cell, "columnHeader": .cell, "rowHeader": .cell,
        "tree": .outline, "treeItem": .row, "menu": .menu, "menuListPopup": .menu, "menuBar": .menuBar,
        "menuItem": .menuItem, "menuItemCheckBox": .menuItem, "menuItemRadio": .menuItem, "menuListOption": .menuItem,
        "toolbar": .toolbar, "splitter": .splitter, "scrollBar": .scrollBar, "colorWell": .colorWell,
        "date": .group, "dateTime": .group, "inputTime": .group,
    ]
    private static let landmarks: Set<String> = [
        "main", "navigation", "banner", "contentInfo", "complementary", "region", "search", "form",
    ]
    private static let leaves: Set<String> = [
        "staticText", "button", "toggleButton", "checkBox", "switch", "radioButton", "menuItem", "menuItemCheckBox",
        "menuItemRadio", "menuListOption", "listBoxOption", "slider", "spinButton", "progressIndicator", "meter",
        "image", "scrollBar", "splitter", "textField", "searchBox", "textFieldWithComboBox", "tab", "comboBoxSelect",
    ]
    private static let controls: Set<String> = [
        "button", "toggleButton", "popUpButton", "comboBoxSelect", "comboBoxMenuButton", "link", "checkBox", "switch",
        "radioButton", "tab", "textField", "searchBox", "textFieldWithComboBox", "slider", "spinButton", "menuItem",
        "menuItemCheckBox", "menuItemRadio", "menuListOption", "listBoxOption", "disclosureTriangle", "colorWell",
    ]
    private static let layout: Set<String> = [
        "genericContainer", "none", "paragraph", "labelText", "inlineTextBox", "lineBreak", "listMarker", "ignored",
        "unknown",
        "section", "layoutTable", "layoutTableRow", "layoutTableCell", "rootWebArea", "rowGroup",
    ]

    /// The Mac's role for a part.
    ///
    /// - Parameter node: The part.
    /// - Returns: A group for anything without a closer match.
    static func role(_ node: PageNode) -> NSAccessibility.Role {
        if node.role == "rootWebArea" {
            if #available(macOS 26.0, *) { return .webAreaRole }
        }
        if node.role == "heading" { return .headingRole }
        if node.states.contains("multiline"), roles[node.role] == .textField { return .textArea }
        return roles[node.role] ?? .group
    }

    /// The finer kind of a part, where the Mac has one.
    ///
    /// - Parameter node: The part.
    /// - Returns: The kind, or nil.
    static func subrole(_ node: PageNode) -> NSAccessibility.Subrole? {
        switch node.role {
        case "switch": .switch
        case "tab": .tabButtonSubrole
        case "toggleButton": .toggle
        case "searchBox": .searchField
        case "textField" where node.states.contains("protected"): .secureTextField
        case "dialog", "alertDialog": .dialog
        case "descriptionList": .descriptionList
        default: nil
        }
    }

    /// Whether a part only arranges others, so an assistive app sees what is in it instead.
    ///
    /// - Parameter node: The part.
    /// - Returns: True for plain boxes without a name.
    static func skips(_ node: PageNode) -> Bool {
        if node.states.contains("ignored") || node.states.contains("invisible") { return true }
        if node.role == "staticText" { return node.name.allSatisfy(\.isWhitespace) }
        if ["inlineTextBox", "lineBreak", "none"].contains(node.role) { return true }
        // The top of an embedded document stays, so its frame has contents.
        if node.role == "rootWebArea" { return false }
        return layout.contains(node.role) && node.name.isEmpty
    }

    /// Whether everything inside a part is already said by the part itself.
    ///
    /// - Parameter node: The part.
    /// - Returns: True for buttons, fields, pictures and text.
    static func isLeaf(_ node: PageNode) -> Bool { leaves.contains(node.role) }

    /// Whether a person can use a part.
    ///
    /// - Parameter node: The part.
    /// - Returns: True for links, buttons, fields and the like.
    static func isControl(_ node: PageNode) -> Bool { controls.contains(node.role) }

    /// Whether a part is a field to type in.
    ///
    /// - Parameter node: The part.
    /// - Returns: True for text, search and password fields.
    static func isField(_ node: PageNode) -> Bool {
        ["textField", "searchBox", "textFieldWithComboBox"].contains(node.role)
    }

    /// Whether a part marks a region of the page to jump to.
    ///
    /// - Parameter node: The part.
    /// - Returns: True for the main content, navigation, search and similar regions.
    static func isLandmark(_ node: PageNode) -> Bool {
        landmarks.contains(node.role) && (node.role != "region" && node.role != "form" || !node.name.isEmpty)
    }

    /// The kinds of parts VoiceOver's rotor offers.
    static let rotors: [NSAccessibilityCustomRotor.RotorType] = [
        .heading, .link, .landmark, .textField, .image, .table, .list,
    ]

    /// Whether a part belongs in one of those lists.
    ///
    /// - Parameters:
    ///   - node: The part.
    ///   - kind: The list.
    /// - Returns: Whether it belongs.
    static func matches(_ node: PageNode, _ kind: NSAccessibilityCustomRotor.RotorType) -> Bool {
        switch kind {
        case .heading: node.role == "heading"
        case .link: node.role == "link"
        case .landmark: isLandmark(node)
        case .textField: isField(node)
        case .image: roles[node.role] == .image
        case .table: roles[node.role] == .table
        case .list: roles[node.role] == .list
        default: false
        }
    }

    /// The words that describe a landmark.
    ///
    /// - Parameter node: The part.
    /// - Returns: A short localized description, or nil for the Mac's own.
    static func description(_ node: PageNode) -> String? {
        switch node.role {
        case "main": String(localized: "main content")
        case "navigation": String(localized: "navigation")
        case "banner": String(localized: "banner")
        case "contentInfo": String(localized: "page information")
        case "complementary": String(localized: "additional content")
        case "search": String(localized: "search area")
        case "article": String(localized: "article")
        default: nil
        }
    }
}
