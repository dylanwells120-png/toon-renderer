import Foundation

/// Simple undo/redo history for editor snapshots.
///
/// `record` stores the state before an edit. `undo` returns the state to
/// restore and keeps the current state for redo. The stack is capped so a
/// long session does not grow without limit.
public struct UndoHistory<State> {
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    public let limit: Int

    public init(limit: Int = 100) {
        self.limit = max(1, limit)
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Records the state before an edit. Clears the redo stack.
    public mutating func record(_ state: State) {
        undoStack.append(state)
        if undoStack.count > limit {
            undoStack.removeFirst(undoStack.count - limit)
        }
        redoStack.removeAll()
    }

    /// Returns the previous state and stores `current` for redo.
    public mutating func undo(current: State) -> State? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    /// Returns the next state and stores `current` for undo.
    public mutating func redo(current: State) -> State? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
