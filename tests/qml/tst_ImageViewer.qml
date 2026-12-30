// Dogfood 2026-10-21, items 1 and 3: a picture in a text (a ticket's, a
// note's) opened only as the small copy the text draws. A click or Enter
// opens it whole in the file viewer: fitted or at 100 %, + − and Ctrl+wheel
// zoom, ← → through the other pictures, Esc closes.
import QtQuick
import QtTest
import TodoCpp
import "../../qml/ImageGallery.js" as ImageGallery

TestCase {
    id: tc
    name: "ImageViewer"
    when: windowShown
    visible: true
    width: 1100
    height: 760

    Item { id: host; anchors.fill: parent }
    readonly property url bigFile: Qt.resolvedUrl("data/big-shot.png")
    readonly property url smallFile: Qt.resolvedUrl("data/small-shot.png")

    function stored(url) {
        const added = AppController.importAttachments([url], false);
        compare(added.length, 1);
        return String(added[0].id);
    }
    function viewer() {
        return createTemporaryQmlObject('import TodoCpp; FileViewerDialog {}', host);
    }
    // The first item named `name` (and labelled `label`, when given).
    function child(item, name, label) {
        if (!item) return null;
        if (item.objectName === name && (label === undefined || item.label === label)) return item;
        const kids = item.children || [];
        for (let i = 0; i < kids.length; i++) {
            const f = child(kids[i], name, label);
            if (f) return f;
        }
        return null;
    }

    function test_identical_tracker_names_require_a_choice_before_opening_a_file() {
        const first = stored(tc.smallFile);
        const second = stored(tc.bigFile);
        const files = [{attId: first, name: "shot.png", attachmentId: "41"},
                       {attId: second, name: "shot.png", attachmentId: "42"}];
        const g = ImageGallery.build("tracker-image:loading/shot.png", "task", files, []);
        compare(g.index, [0, 1]);
        compare(ImageGallery.build("tracker-image:loading/SHOT.png", "task", files, []).index, [0, 1]);
        compare(ImageGallery.build("attachments/" + second, "task", files, []).index, 1);
        const v = viewer();
        v.showImages(g.items, g.index);
        const picker = findChild(v.contentItem, "file-viewer-image-choice");
        tryCompare(v, "opened", true);
        tryVerify(() => picker.visible && picker.activeFocus);
        compare(v.attId, "");
        compare(picker.count, 2);
        tryVerify(() => picker.itemAtIndex(1) && picker.itemAtIndex(1).text.endsWith("42"));
        mouseClick(picker.itemAtIndex(1));
        tryCompare(picker, "visible", false);
        compare(v.attId, second);
        compare(v.imageIndex, 1);
        keyClick(Qt.Key_Left);
        compare(v.attId, first);
        v.close();
    }

    function test_the_viewer_keys() {
        const big = stored(tc.bigFile);
        const small = stored(tc.smallFile);
        const v = viewer();
        v.showImages([{ attId: big, name: "big-shot.png" }, { attId: small, name: "small-shot.png" }], 0);
        tryCompare(v, "opened", true);
        const pic = findChild(v.contentItem, "file-viewer-image");
        verify(pic !== null);
        tryCompare(pic, "status", Image.Ready);
        // Its own pixels, fitted into the window.
        compare(pic.implicitWidth, 2400);
        verify(v.fit);
        verify(v.scaleNow < 1, "a big picture is not fitted: " + v.scaleNow);
        verify(pic.width <= findChild(v.contentItem, "file-viewer-flick").width + 1);

        keyClick(Qt.Key_1);
        verify(!v.fit);
        compare(v.scaleNow, 1);
        compare(pic.width, 2400);
        const flick = findChild(v.contentItem, "file-viewer-flick");
        verify(flick.interactive, "a picture bigger than the window cannot be dragged about");
        keyClick(Qt.Key_Minus);
        fuzzyCompare(v.scaleNow, 0.8, 0.001);
        keyClick(Qt.Key_Plus);
        fuzzyCompare(v.scaleNow, 1, 0.001);
        keyClick(Qt.Key_0);
        verify(v.fit);

        // Ctrl+wheel zooms; the wheel alone does not.
        const fitted = v.scaleNow;
        mouseWheel(flick, flick.width / 2, flick.height / 2, 0, 120, Qt.NoButton, Qt.ControlModifier);
        verify(!v.fit);
        fuzzyCompare(v.scaleNow, fitted * 1.25, 0.001);
        keyClick(Qt.Key_0);

        // ← → through the text's pictures, round the ends.
        keyClick(Qt.Key_Right);
        compare(v.imageIndex, 1);
        compare(v.attId, small);
        tryCompare(pic, "status", Image.Ready);
        compare(v.scaleNow, 1, "a small picture is never blown up");
        keyClick(Qt.Key_Right);
        compare(v.imageIndex, 0);
        keyClick(Qt.Key_Left);
        compare(v.imageIndex, 1);

        keyClick(Qt.Key_Escape);
        tryCompare(v, "opened", false);
    }

    function test_image_list_without_a_file_session_closes_on_profile_change() {
        const owner = AppController.activeProfileId;
        const image = stored(tc.smallFile);
        const other = AppController.createProfile("Gallery profile " + Date.now(), "");
        verify(other && other !== owner);
        const v = viewer();
        try {
            AppController.activeProfileId = owner;
            v.showImages([{ attId: image, name: "old-profile.png" }], 0);
            tryCompare(v, "opened", true);
            compare(v.session, "");
            AppController.activeProfileId = other;
            tryCompare(v, "visible", false);
            compare(v.images.length, 0);
        } finally {
            v.close();
            AppController.activeProfileId = owner;
            AppController.deleteProfile(other);
            AppController.clearPendingUndo();
        }
    }

    // A ticket's picture nobody fetched: a readable error, never a blank.
    function test_a_picture_that_cannot_be_fetched_says_why() {
        const v = viewer();
        v.showImages([{ attId: "", name: "x.png", taskId: "no-such-task", attachmentId: "1" }], 0);
        tryCompare(v, "opened", true);
        verify(v.imageError.length > 0, "no error shown");
        const err = findChild(v.contentItem, "file-viewer-image-error");
        verify(err.visible);
        keyClick(Qt.Key_Escape);
        tryCompare(v, "opened", false);
    }

    function richReadOnly(text) {
        const ed = createTemporaryQmlObject(
            'import TodoCpp; MdBlockEditor { width: 900; height: 600; readOnly: true; rich: true; wholeDocument: true; noteType: true }', host);
        ed.text = text;
        return ed;
    }

    // The figure a read text draws is clicked: the picture opens whole.
    function test_a_click_on_a_drawn_picture_opens_it() {
        const big = stored(tc.bigFile);
        const small = stored(tc.smallFile);
        const ed = richReadOnly("Look:\n\n![Big one](attachments/" + big + ")\n\ntext\n\n![](attachments/" + small + ")\n");
        let open = null;
        tryVerify(() => { open = child(ed, "md-live-image-open", "Big one"); return open !== null && open.visible && open.width > 0; },
                  3000, "the figure has nothing to click");
        const other = child(ed, "md-live-image-open", I18n.t("notes.image.open"));
        verify(other !== null);
        // Laid out: the two figures one above the other, not on one spot.
        tryVerify(() => Math.abs(open.mapToItem(ed, 0, 0).y - other.mapToItem(ed, 0, 0).y) >= open.height, 3000,
                  "the figures overlap: " + open.mapToItem(ed, 0, 0).y + " " + other.mapToItem(ed, 0, 0).y + " h " + open.height);
        mouseClick(open);
        const preview = child(ed, "md-live-preview");
        verify(preview !== null);
        tryVerify(() => preview._imageViewer !== null && preview._imageViewer.opened, 3000, "the viewer did not open");
        const v = preview._imageViewer;
        compare(v.images.length, 2, "the text's other picture is not a → away");
        compare(v.attId, big);
        keyClick(Qt.Key_Right);
        compare(v.attId, small);
        keyClick(Qt.Key_Escape);
        tryCompare(v, "opened", false);
    }

    // The caret on a picture's line of a read text: Enter opens it.
    function test_enter_on_a_picture_opens_it() {
        failOnWarning(/Binding loop detected/);
        const small = stored(tc.smallFile);
        const ed = richReadOnly("First line\n\n![shot](attachments/" + small + ")\n\nlast\n");
        const field = findChild(ed, "md-block-field");
        tryVerify(() => field.visible);
        field.forceActiveFocus();
        field.cursorPosition = 2;
        keyClick(Qt.Key_Return);
        const preview = child(ed, "md-live-preview");
        verify(!preview._imageViewer || !preview._imageViewer.opened, "Enter on plain text opened a picture");
        field.forceActiveFocus();
        field.cursorPosition = field.text.indexOf("![shot]") + 3;
        keyClick(Qt.Key_Return);
        tryVerify(() => preview._imageViewer !== null && preview._imageViewer.opened, 3000, "Enter did not open the picture");
        compare(preview._imageViewer.attId, small);
        compare(field.text.indexOf("\n\n\n"), -1, "Enter wrote into read-only text");
        keyClick(Qt.Key_Escape);
        tryCompare(preview._imageViewer, "opened", false);
    }

    // Owner, 2026-10-23: a thumbnail under a folded description opened its
    // one picture. It opens the gallery of the text's pictures, at that one;
    // the wheel over a fitted picture walks it.
    function test_a_thumbnail_opens_the_gallery_and_the_wheel_walks_it() {
        const big = stored(tc.bigFile);
        const small = stored(tc.smallFile);
        const ed = richReadOnly("Look:\n\n![a](attachments/" + big + ")\n\n![b](attachments/" + small + ")\n");
        let preview = null;
        tryVerify(() => { preview = child(ed, "md-live-preview"); return preview !== null && child(ed, "md-live-image-open", "b") !== null; },
                  3000, "the text is not drawn");
        ed.openImage(small, "b");
        tryVerify(() => preview._imageViewer !== null && preview._imageViewer.opened, 3000, "the viewer did not open");
        const v = preview._imageViewer;
        compare(v.images.length, 2, "a thumbnail opened only its own picture");
        compare(v.imageIndex, 1, "the gallery does not start at the clicked picture");
        compare(v.attId, small);
        const flick = findChild(v.contentItem, "file-viewer-flick");
        tryCompare(findChild(v.contentItem, "file-viewer-image"), "status", Image.Ready);
        waitForRendering(flick);
        mouseWheel(flick, flick.width / 2, flick.height / 2, 0, -120);
        compare(v.imageIndex, 0, "the wheel did not go on to the next picture");
        mouseWheel(flick, flick.width / 2, flick.height / 2, 0, 120);
        compare(v.imageIndex, 1, "the wheel did not go back");
        keyClick(Qt.Key_Escape);
        tryCompare(v, "opened", false);
    }

    // A ticket's pictures in the order they are read: the description's,
    // then the comments', then the files no text shows.
    function test_the_ticket_gallery_follows_the_reading_order() {
        const a = "a".repeat(32) + ".png", b = "b".repeat(32) + ".png", c = "c".repeat(32) + ".png";
        const ticket = [{ attId: c, name: "c.png", attachmentId: "3" }, { attId: "", name: "x.png", attachmentId: "9" },
                        { attId: b, name: "b.png", attachmentId: "2" }, { attId: a, name: "a.png", attachmentId: "1" }];
        const order = ["attachments/" + a, "attachments/" + b, "attachments/" + c];
        const g = ImageGallery.build("attachments/" + b, "t1", ticket, [], order);
        compare(g.items.map((i) => i.name).join(","), "a.png,b.png,c.png,x.png");
        compare(g.index, 1);
        // No order: as the tracker lists them.
        compare(ImageGallery.build("attachments/" + b, "t1", ticket, []).items[0].name, "c.png");
    }
}
