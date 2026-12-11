import QtQuick
import QtQuick.Templates as T
import Quickshell.Io
import qs.Commons
import qs.Ui

// Single-line text field built on TextEdit instead of TextInput.
//
// On Qt builds without qtdeclarative bcbfae67, TextInput fetches the whole
// clipboard text on every clipboard change just to update canPaste, with no
// size or time limit, so a hostile clipboard owner can freeze the shell while
// any TextInput exists. TextEdit only looks at the advertised formats.
// Pasting (Ctrl+V, Shift+Insert, middle click) goes through wl-paste with a
// time and size limit instead of Qt's synchronous read, and drops are refused.
T.TextArea {
  id: root

  property color foreground: Color.foreground
  property color accent: Color.accent
  // Digits only (typing and pasting); the caller still clamps the value.
  property bool numeric: false
  property real horizontalOffset: 0
  property int editRevision: 0
  readonly property real contentInset: Style.spacing.controlPaddingX + Border.left(borderSpec)
  readonly property var borderSpec: Border.controlSpec(activeFocus ? "focus" : hovered ? "hover-cursor" : "normal", foreground, accent)

  // Emitted before the field's own key handling; set event.accepted to take
  // the key.
  signal keyPressed(var event)
  signal accepted()

  readonly property int pasteLimit: 16384
  // Prints the clipboard text, or exits non-zero: wl-paste failed, was killed
  // after 2 s, or offered more than pasteLimit bytes (it never gets to
  // deliver more than pasteLimit + 1).
  readonly property string pasteScript:
      'export LC_ALL=C\n'
    + 'set -o pipefail\n'
    + 'data=$(timeout -s KILL 2 wl-paste --no-newline --type text "$@" 2>/dev/null | head -c ' + (pasteLimit + 1) + ' && printf x) || exit 1\n'
    + 'data=${data%x}\n'
    + '[ ${#data} -le ' + pasteLimit + ' ] || exit 3\n'
    + 'printf %s "$data"\n'

  textFormat: TextEdit.PlainText
  wrapMode: TextEdit.NoWrap
  selectByMouse: true
  activeFocusOnTab: true
  inputMethodHints: numeric ? Qt.ImhDigitsOnly : Qt.ImhNone
  clip: true
  implicitWidth: 200
  implicitHeight: Math.max(font.pixelSize, contentHeight) + topPadding + bottomPadding
  font.family: Style.font.family
  font.pixelSize: Style.font.body
  color: foreground
  selectionColor: Style.selectionFillFor(foreground, accent)
  selectedTextColor: foreground
  leftPadding: contentInset - horizontalOffset
  rightPadding: Style.spacing.controlPaddingX + Border.right(borderSpec) + horizontalOffset
  topPadding: Style.spacing.inputPaddingY + Border.top(borderSpec)
  bottomPadding: Style.spacing.inputPaddingY + Border.bottom(borderSpec)

  // Keep the cursor in view: a NoWrap TextEdit doesn't scroll by itself.
  onCursorRectangleChanged: {
    if (cursorRectangle.x < contentInset)
      horizontalOffset = Math.max(0, horizontalOffset + cursorRectangle.x - contentInset)
    else if (cursorRectangle.x > width - contentInset)
      horizontalOffset += cursorRectangle.x - width + contentInset
  }

  onTextChanged: editRevision++

  function requestPaste(primary) {
    if (pasteProc.running) return
    pasteProc.revision = editRevision
    pasteProc.start = selectionStart
    pasteProc.end = selectionEnd
    pasteProc.command = ["bash", "-c", pasteScript, "bash"].concat(primary ? ["--primary"] : [])
    pasteProc.running = true
  }

  Keys.onPressed: function(event) {
    root.keyPressed(event)
    if (event.accepted) return
    if (event.matches(StandardKey.Paste)) {
      root.requestPaste(false)
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      if (inputMethodComposing) return
      // Ctrl+Enter is left to the parent (the editor's save shortcut).
      if (event.modifiers & Qt.ControlModifier) return
      root.editingFinished()
      root.accepted()
      event.accepted = true
      return
    }
    if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
      var forward = event.key !== Qt.Key_Backtab && !(event.modifiers & Qt.ShiftModifier)
      nextItemInFocusChain(forward).forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason)
      event.accepted = true
      return
    }
    if (numeric && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier))
        && /[^\x00-\x1f\x7f]/.test(event.text) && !/^[0-9]+$/.test(event.text))
      event.accepted = true
  }

  background: BorderSurface {
    color: Style.controlFill(root.activeFocus, root.hovered, root.foreground, root.accent)
    borderSpec: root.borderSpec
    radius: Style.cornerRadius
  }

  Text {
    x: root.contentInset
    y: root.topPadding
    width: root.availableWidth
    text: root.placeholderText
    textFormat: Text.PlainText
    font: root.font
    color: Qt.darker(root.foreground, 1.6)
    elide: Text.ElideRight
    visible: !root.length && !root.preeditText
  }

  // Middle click would paste the primary selection synchronously.
  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.MiddleButton
    onPressed: function(mouse) {
      root.forceActiveFocus()
      root.cursorPosition = root.positionAt(mouse.x, mouse.y)
      root.requestPaste(true)
    }
  }

  DropArea {
    anchors.fill: parent
    onEntered: function(drag) { drag.accepted = false }
  }

  Process {
    id: pasteProc
    property int revision: -1
    property int start: 0
    property int end: 0
    stdout: StdioCollector { id: pasteOut; waitForEnd: true }
    onExited: function(code) {
      // Dropped if it failed, or the field changed while it ran.
      if (code !== 0 || revision !== root.editRevision || !root.activeFocus
          || start !== root.selectionStart || end !== root.selectionEnd) return
      var value = String(pasteOut.text || "").replace(/[\r\n\t\u2028\u2029]+/g, " ")
      if (root.numeric) value = value.replace(/[^0-9]/g, "")
      if (value === "") return
      root.remove(start, end)
      root.insert(start, value)
      root.cursorPosition = start + value.length
      root.textEdited()
    }
  }
}
