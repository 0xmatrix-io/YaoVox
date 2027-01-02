// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A shared structural test for spoken targets and directional navigation.
/// Never infer a sidebar from an app name or text inside a document.
enum Sidebar {
    static func requested(_ words:String) -> Bool {
        let key = WindowCommand.name(words)
        guard !["显示侧边栏","隐藏侧边栏","侧边栏按钮","展开侧边栏","收起侧边栏"].contains(where:key.contains)
        else {return false}
        return ["侧栏","侧边栏","左边栏","导航栏","sidebar"].contains(where:key.contains)
    }

    static func marked(role:String,subrole:String,id:String) -> Bool {
        guard ["AXGroup","AXOutline","AXList","AXListBox","AXTable","AXBrowser","AXGrid",
               "AXScrollArea","AXToolbar","AXNavigation","AXSourceList","AXLandmarkNavigation"].contains(role) else {return false}
        if ["AXSourceList","AXLandmarkNavigation","AXSidebar","AXNavigation"].contains(subrole) ||
            ["AXSourceList","AXNavigation","AXLandmarkNavigation"].contains(role) {return true}
        let name = id.lowercased()
        return ["sidebar","side_bar","navigationpane","navigation_pane","navigation-list","nav-list","sourcelist"].contains(where:name.contains)
            || ["navigation","nav","source_list","侧栏","侧边栏","导航栏"].contains(name)
    }

    static func firstPane(_ roles:[String]) -> Int? {
        let panes = ["AXGroup","AXScrollArea","AXOutline","AXList","AXTable","AXSplitGroup","AXLayoutArea"]
        // Decoration and connection status can precede both real panes.
        let overlays = ["AXImage","AXStaticText","AXBusyIndicator","AXProgressIndicator","AXActivityIndicator"]
        guard let i = roles.firstIndex(where:{!overlays.contains($0)}), i + 2 < roles.count,
              panes.contains(roles[i]), roles[i+1] == "AXSplitter", panes.contains(roles[i+2]) else {return nil}
        return i
    }
}
