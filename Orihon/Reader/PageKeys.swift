import UIKit

/// The keys of a keyboard, and of the small remotes for turning pages, which send the same ones.
enum PageKey: String, CaseIterable {
    case left, right, next, previous, controls

    private var inputs: [String] {
        switch self {
        case .left: [UIKeyCommand.inputLeftArrow]
        case .right: [UIKeyCommand.inputRightArrow]
        case .next: [UIKeyCommand.inputDownArrow, UIKeyCommand.inputPageDown, " "]
        case .previous: [UIKeyCommand.inputUpArrow, UIKeyCommand.inputPageUp]
        case .controls: [UIKeyCommand.inputEscape, "\r"]
        }
    }

    static func commands(_ action: Selector) -> [UIKeyCommand] {
        allCases.flatMap { key in
            key.inputs.map { input in
                let command = UIKeyCommand(input: input, modifierFlags: [], action: action)
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }
    }

    init?(_ command: UIKeyCommand) {
        guard let key = Self.allCases.first(where: { $0.inputs.contains(command.input ?? "") }) else { return nil }
        self = key
    }
}
