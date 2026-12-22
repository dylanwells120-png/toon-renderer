#if os(macOS)
import AppKit
import ImageIO
import ToonCore

/// Fills a popup with the library textures, one submenu per category, with a
/// small picture of each.
@MainActor
enum TextureMenu {
    static func fill(_ popup: NSPopUpButton, leading: [(title: String, id: String)]) {
        popup.removeAllItems()
        guard let menu = popup.menu else { return }
        func add(_ title: String, _ id: String, to menu: NSMenu) {
            let item = NSMenuItem(title: title, action: #selector(Picker.pick(_:)), keyEquivalent: "")
            item.representedObject = id
            item.target = Picker.shared
            menu.addItem(item)
        }
        // The first item is the popup's face: it shows the chosen texture.
        for entry in leading {
            popup.addItem(withTitle: entry.title)
            popup.lastItem?.representedObject = entry.id
        }
        menu.addItem(.separator())
        for category in TextureLibrary.shared.categories {
            let item = NSMenuItem(title: category.name, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: category.name)
            submenu.delegate = Picker.shared
            for texture in category.textures { add(texture.name, texture.id, to: submenu) }
            item.submenu = submenu
            menu.addItem(item)
        }
        Picker.shared.register(popup)
    }

    static func selection(in popup: NSPopUpButton) -> String? {
        popup.selectedItem?.representedObject as? String
    }

    /// Shows `id`. A library texture gets an item of its own at the end of
    /// the menu, because a popup cannot select inside a submenu.
    static func select(_ id: String, in popup: NSPopUpButton) {
        if let last = popup.itemArray.last, last.tag == chosenTag { popup.menu?.removeItem(last) }
        if let item = popup.itemArray.first(where: { $0.representedObject as? String == id && $0.submenu == nil }) {
            popup.select(item)
            return
        }
        let name = TextureLibrary.shared.texture(named: id)?.name ?? "Missing: \(id)"
        let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
        item.representedObject = id
        item.tag = chosenTag
        item.image = thumbnail(id)
        popup.menu?.addItem(item)
        popup.select(item)
    }

    private static let chosenTag = 7_301
    private static var thumbnails: [String: NSImage] = [:]

    static func thumbnail(_ id: String) -> NSImage? {
        if let image = thumbnails[id] { return image }
        guard let url = TextureLibrary.shared.colorURL(id),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 64,
              ] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: picture, size: NSSize(width: 18, height: 18))
        thumbnails[id] = image
        return image
    }

    @MainActor
    private final class Picker: NSObject, NSMenuDelegate {
        static let shared = Picker()
        private let popups = NSHashTable<NSPopUpButton>.weakObjects()

        func register(_ popup: NSPopUpButton) { popups.add(popup) }

        @objc func pick(_ item: NSMenuItem) {
            guard let id = item.representedObject as? String,
                  let top = item.menu?.supermenu,
                  let popup = popups.allObjects.first(where: { $0.menu === top }) else { return }
            TextureMenu.select(id, in: popup)
            popup.sendAction(popup.action, to: popup.target)
        }

        func menuWillOpen(_ menu: NSMenu) {
            for item in menu.items where item.image == nil {
                item.image = (item.representedObject as? String).flatMap(TextureMenu.thumbnail)
            }
        }
    }
}
#endif
