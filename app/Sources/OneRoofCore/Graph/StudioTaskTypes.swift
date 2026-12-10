import Foundation

// LAB-3005 · LAB-3004 · Studio task types (initiative "Intelligent model routing", System design § 1). Every model
// block in a Factory recipe says what kind of step it is, from a small closed list, so a router can learn per type and
// experiments can be compared across systems. The file format is one optional key on a model role:
//
//     roles:
//       planner: {by: model, agent: section-planner, model: claude-sonnet-4-5, task_type: plan}
//
// These are separate from the coding-session `TaskKind` values; those stay as they are. R0 reads them: an unknown value
// is an error on any recipe; a model role with no task type is a warning on a playbook → HTML recipe (archetype 4),
// whose steps are what the router is first trained on.

/// The eight studio task types (closed list).
public enum StudioTaskType: String, CaseIterable, Sendable, Codable {
    case classify, extract
    case answerFromSource = "answer-from-source"
    case plan
    case writeSection = "write-section"
    case generateHTML = "generate-html"
    case critique, summarise

    /// What the model does, in plain words.
    public var does: String {
        switch self {
        case .classify: return "pick a label from a fixed set"
        case .extract: return "pull typed fields from text"
        case .answerFromSource: return "answer a question from a given text"
        case .plan: return "turn rules plus facts into an ordered plan"
        case .writeSection: return "write prose against a brief"
        case .generateHTML: return "produce valid, styled HTML from content and a template"
        case .critique: return "score output against a rubric"
        case .summarise: return "shorten while keeping the facts"
        }
    }

    /// The initiative's first guess at how hard the step is (a router learns the real spread).
    public var likelyDifficulty: String {
        switch self {
        case .classify: return "low"
        case .extract, .summarise: return "low–medium"
        case .answerFromSource, .critique: return "medium"
        case .writeSection: return "medium–high"
        case .plan, .generateHTML: return "high"
        }
    }

    /// The key a model role carries it under.
    public static let key = "task_type"
}

public extension GraphRole {
    /// The role's declared task type, as written (nil = none).
    var taskTypeValue: String? { properties[StudioTaskType.key]?.string }
    /// The declared task type, when it is one of the eight.
    var taskType: StudioTaskType? { taskTypeValue.flatMap(StudioTaskType.init(rawValue:)) }
}

public enum StudioTaskTypes {
    /// The recipe pattern of archetype 4 (playbook → HTML): its model roles must say their task type.
    public static let requiredPattern = "playbook-to-html"

    /// A role is played by a model (a language model or a small trained one).
    static func isModel(_ r: GraphRole) -> Bool {
        let by = (r.by ?? "model").lowercased()
        return !["code", "person", "people", "human"].contains(by)
    }

    /// R0's task-type rules on one recipe graph: (message, severity, role id).
    public static func problems(_ g: Graph) -> [(message: String, severity: CanvasProblem.Severity, role: String)] {
        let required = g.frame("pattern")?.pattern == requiredPattern
        let allowed = StudioTaskType.allCases.map(\.rawValue).joined(separator: ", ")
        var out: [(String, CanvasProblem.Severity, String)] = []
        for r in g.roles.sorted(by: { $0.id < $1.id }) {
            if let v = r.taskTypeValue {
                if StudioTaskType(rawValue: v) == nil {
                    out.append(("role \(r.id): task_type \(v) is not a studio task type (one of \(allowed))", .error, r.id))
                } else if !isModel(r) {
                    out.append(("role \(r.id): task_type is for model blocks; \(r.id) is played by \(r.by ?? "code")", .warning, r.id))
                }
            } else if required, isModel(r) {
                out.append(("role \(r.id): a model block on a playbook → HTML recipe says its task_type (one of \(allowed))", .warning, r.id))
            }
        }
        return out
    }
}
