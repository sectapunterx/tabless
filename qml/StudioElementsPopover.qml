pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP

// Categorized catalog popup opened from the "+ Elements" button in the top Studio bar.
QQC.Popup {
    id: root
    objectName: "ws-elements-popover"

    property string activeCategory: "all"
    property string searchQuery: ""

    signal elementPicked(string elementType)

    width: Math.min(Theme.px(640), parent ? parent.width - Theme.px(32) : Theme.px(640))
    height: Math.min(Theme.px(520), parent ? parent.height - Theme.px(72) : Theme.px(520))
    padding: Theme.spLg
    closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutsideParent

    onOpened: {
        root.searchQuery = "";
        searchInput.text = "";
        searchInput.forceActiveFocus();
    }

    background: Rectangle {
        radius: Theme.radiusXl
        color: Theme.panel
        border.width: 1
        border.color: Theme.borderStrong
    }

    readonly property var filteredCatalog: {
        const q = root.searchQuery.trim().toLowerCase();
        const cat = root.activeCategory;
        const out = [];
        for (let i = 0; i < WP.WIDGET_CATALOG.length; i++) {
            const item = WP.WIDGET_CATALOG[i];
            if (cat !== "all" && item.category !== cat) continue;
            if (q.length > 0) {
                const title = I18n.t(item.titleKey).toLowerCase();
                const desc = I18n.t(item.descKey).toLowerCase();
                const typeMatch = String(item.type).toLowerCase().indexOf(q) >= 0;
                if (title.indexOf(q) < 0 && desc.indexOf(q) < 0 && !typeMatch) continue;
            }
            out.push(item);
        }
        return out;
    }

    contentItem: ColumnLayout {
        spacing: Theme.spMd

        // Header & Search
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            Icon { name: "bolt"; size: Theme.iconSize; color: Theme.accentStrong }
            Text {
                textFormat: Text.PlainText
                text: I18n.t("ws.elements.title")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
            }
            Item { Layout.fillWidth: true }
            QQC.TextField {
                id: searchInput
                objectName: "ws-elements-search"
                Layout.preferredWidth: Theme.px(220)
                implicitHeight: Theme.px(30)
                placeholderText: I18n.t("ws.elements.searchPh")
                color: Theme.text
                placeholderTextColor: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                background: FieldFrame {}
                onTextChanged: root.searchQuery = text
            }
        }

        // Category pills
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spXs
            Repeater {
                model: WP.WIDGET_CATEGORIES
                delegate: PillButton {
                    id: catPill
                    required property var modelData
                    objectName: "ws-cat-" + String(catPill.modelData.id)
                    small: true
                    primary: root.activeCategory === catPill.modelData.id
                    solid: root.activeCategory === catPill.modelData.id && Style.fills
                    text: I18n.t(String(catPill.modelData.titleKey))
                    onClicked: root.activeCategory = String(catPill.modelData.id)
                }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: Theme.border }

        // 2-column scrollable catalog cards (Flickable avoids ScrollView zero-width GridLayout overlap)
        Flickable {
            id: catFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: width
            contentHeight: catGrid.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            QQC.ScrollBar.vertical: ThinScrollBar {}

            GridLayout {
                id: catGrid
                width: catFlick.width - Theme.spSm
                columns: 2
                columnSpacing: Theme.spSm
                rowSpacing: Theme.spSm

                Repeater {
                    model: root.filteredCatalog
                    delegate: Rectangle {
                        id: card
                        required property var modelData
                        objectName: "ws-add-" + String(card.modelData.type)
                        Layout.preferredWidth: Math.floor((catGrid.width - catGrid.columnSpacing) / 2)
                        Layout.maximumWidth: Layout.preferredWidth
                        implicitHeight: Math.max(Theme.px(66), cardRow.implicitHeight + 2 * Theme.spMd)
                        radius: Theme.radiusLg
                        color: cardCA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard
                        border.width: 1
                        border.color: cardCA.hovered ? Theme.accent : Theme.border

                        RowLayout {
                            id: cardRow
                            anchors.fill: parent
                            anchors.margins: Theme.spMd
                            spacing: Theme.spMd

                            Rectangle {
                                Layout.alignment: Qt.AlignTop
                                width: Theme.px(32); height: Theme.px(32)
                                radius: Theme.radiusMd
                                color: Theme.accentSoft
                                Icon {
                                    anchors.centerIn: parent
                                    name: String(card.modelData.icon || "columns")
                                    size: Theme.iconSize
                                    color: Theme.accentStrong
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: Theme.spXs
                                    Text {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: I18n.t(String(card.modelData.titleKey))
                                        color: Theme.text
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsMd
                                        font.weight: Theme.fwTitle
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        textFormat: Text.PlainText
                                        text: String(card.modelData.w) + "×" + String(card.modelData.h)
                                        color: Theme.textDim
                                        font.family: Theme.fontMono
                                        font.pixelSize: Theme.fsXs
                                    }
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 2
                                    elide: Text.ElideRight
                                    text: I18n.t(String(card.modelData.descKey))
                                    color: Theme.textDim
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsXs
                                }
                            }
                        }

                        ClickArea {
                            id: cardCA
                            label: I18n.t(String(card.modelData.titleKey))
                            onActivated: {
                                root.elementPicked(String(card.modelData.type));
                                root.close();
                            }
                        }
                    }
                }
            }
        }
    }
}
