import Foundation

/// Words and icons for the chat's step list ("Working for 36s" while it runs, "Worked for 1m 12s" on the reply).
public enum StepLines {
    /// The verb in front of what a tool step was about ("Read" src/App.tsx), and its SF Symbol.
    public static func verb(tool: String) -> (verb: String, icon: String) {
        switch tool {
        case "read_file": return ("Read", "doc.text")
        case "write_file": return ("Edited", "pencil")
        case "delete_file": return ("Deleted", "trash")
        case "run_command", "bash": return ("Ran", "terminal")
        case "edit_file": return ("Edited", "pencil")
        case "agent": return ("Sub-agent", "person.2")
        case "wait": return ("Waited for something slow", "clock")
        case "send_file": return ("Got a file ready for you", "doc")
        case "list_files": return ("Listed", "folder")
        case "search_files": return ("Searched", "magnifyingglass")
        case "web_search": return ("Searched the web", "globe")
        case "web_open": return ("Opened", "safari")
        case "clone_repo": return ("Cloned", "square.and.arrow.down")
        case "list_repos": return ("Listed your repos", "list.bullet")
        case "search_old_messages": return ("Searched earlier messages", "text.magnifyingglass")
        case "skill_open": return ("Read the skill", "book")
        case "checklist_write": return ("Wrote the checklist", "checklist")
        case "spec_write": return ("Wrote the plan", "doc.plaintext")
        case "write_migration": return ("Changed the database", "cylinder")
        case "milestone_list": return ("Checked the plan", "map")
        case "milestone_add", "milestone_update", "milestone_status", "milestone_delete", "milestone_reorder": return ("Updated the plan", "map")
        // Each Canvas step says what happened to which card (the owner asked, 19 Dec): the card's title follows.
        case "canvas_list", "canvas_search": return ("Looked at the Canvas", "square.on.square")
        case "canvas_open", "canvas_compare": return ("Opened on the Canvas", "square.on.square")
        case "canvas_add": return ("Added to the Canvas", "plus.square.on.square")
        case "canvas_remove": return ("Removed from the Canvas", "minus.square")
        case "canvas_update": return ("Changed on the Canvas", "square.on.square")
        case "canvas_about": return ("Wrote what the app is", "square.on.square")
        case "canvas_tidy": return ("Tidied the Canvas", "square.grid.2x2")
        case "canvas_copy_to_project": return ("Copied from the Canvas", "square.and.arrow.down")
        case "view_image": return ("Looked at", "photo")
        case "ask_secret": return ("Asked you for", "key")
        default:
            if tool.hasPrefix("phone_") { return (RunOutcome.stepLabel(tool: tool, ok: true), "iphone") }
            return (RunOutcome.stepLabel(tool: tool, ok: true), "puzzlepiece.extension")
        }
    }

    /// The steps with something to see. Some models' thinking is only an empty comment (`<!-- -->`) or invisible
    /// characters: opening "Worked 10s" on it showed an empty box (26 Dec).
    public static func shown(_ steps: [ChatStep]) -> [ChatStep] {
        steps.filter { !isBlank($0) }.map { s in
            guard s.kind != "tool", var text = s.text else { return s }
            if text.contains("<!--") {
                text = text.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var s = s
            s.text = s.kind == "thought" ? tidyThought(text) : text
            return s
        }
    }

    /// Some models' thinking is bare headings with nothing between them ("**Planning the fix****Checking the tools**"),
    /// which read as one line with stray asterisks. Rocket's computer tidies new ones (tidyThinking in harness.ts, the
    /// same rule); this is for replies saved before that. Of nothing but headings, the latest says what the AI was doing.
    public static func tidyThought(_ text: String) -> String {
        guard text.contains("**") else { return text }
        var t = text.replacingOccurrences(of: "[\u{200B}\u{2060}\u{FEFF}]", with: "", options: .regularExpression)
        while true {
            let next = t.replacingOccurrences(of: #"(?m)^(\*\*[^*`\n]+)\*{4}(?=[\p{L}\p{N}])"#, with: "$1**\n\n**", options: .regularExpression)
            if next == t { break }
            t = next
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = t.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let headings = parts.allSatisfy { $0.range(of: #"^\*\*[^*\n]+\*\*$"#, options: .regularExpression) != nil }
        return parts.count > 1 && headings ? parts[parts.count - 1] : t
    }

    /// Nothing a reader would see. It stops at the first visible character, so it's cheap on a long thought.
    public static func isBlank(_ step: ChatStep) -> Bool {
        if step.kind == "tool" { return (step.name ?? "").isEmpty }
        var rest = Substring(step.text ?? "")
        while let c = rest.first {
            if rest.hasPrefix("<!--") {
                guard let end = rest.range(of: "-->") else { return true }
                rest = rest[end.upperBound...]
                continue
            }
            let hidden = c.isWhitespace || "*_#>~`-".contains(c)
                || c.unicodeScalars.allSatisfy { $0.properties.generalCategory == .format || $0.properties.generalCategory == .control }
            if !hidden { return false }
            rest = rest.dropFirst()
        }
        return true
    }

    /// A finished step's line: what it was for when the AI said so, otherwise what was done, in plain words. The command
    /// itself is one tap away (27 Dec: a wall of "Ran cd CultivationMMO; cat …").
    public static func line(_ s: ChatStep) -> (words: String, detail: String?) {
        if let about = s.about, !about.isEmpty { return (about, nil) }
        let tool = s.name ?? "", target = s.target.flatMap { $0.isEmpty ? nil : $0 }
        switch tool {
        case "bash", "run_command": return (command(s.input ?? target ?? "").did, nil)
        case "read_file", "write_file", "edit_file", "delete_file", "view_image", "list_files":
            return (verb(tool: tool).verb, target.map { $0.split(separator: "/").last.map(String.init) ?? $0 })
        default: return (verb(tool: tool).verb, showsTarget(tool: tool) ? target : nil)
        }
    }

    /// The step it's on: "Testing the reader on an iPhone", "Writing LibraryView.swift".
    public static func doing(tool: String, about: String?, target: String?) -> String {
        if let about, !about.isEmpty { return about }
        let file = target.flatMap { $0.split(separator: "/").last.map(String.init) }
        switch tool {
        case "bash", "run_command": return command(target ?? "").doing
        case "read_file": return file.map { "Reading \($0)" } ?? "Reading a file"
        case "write_file", "edit_file": return file.map { "Writing \($0)" } ?? "Writing a file"
        case "delete_file": return "Removing a file"
        case "list_files", "search_files": return "Looking through the code"
        case "view_image": return "Looking at a picture"
        case "web_search": return "Searching the web"
        case "web_open": return "Reading a web page"
        case "clone_repo": return "Copying a project in"
        case "agent": return target.map { "Handing off: \($0)" } ?? "A second AI works on a part"
        case "skill_open": return "Reading a guide"
        case "send_file": return "Getting a file ready for you"
        case "wait": return "Waiting for something slow"
        case "ask_secret": return target.map { "Needs this from you: \($0)" } ?? "Needs something from you"
        default:
            if tool.hasPrefix("milestone_") { return "Updating the plan" }
            if tool.hasPrefix("canvas_") { return "Working on the Canvas" }
            if tool.hasPrefix("phone_") { return "Asking your iPhone" }
            return "Working"
        }
    }

    /// What a command does, as far as its text tells: for steps where the AI didn't say.
    public static func command(_ text: String) -> (did: String, doing: String) {
        func has(_ p: String) -> Bool { text.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        if has(#"gh (run|workflow)|/actions/(runs|jobs|workflows)"#) { return ("Checked GitHub’s Mac", "Checking GitHub’s Mac") }
        if has(#"\b(vitest|jest|pytest|ctest|playwright)\b|\b(npm|pnpm|yarn|cargo|go|swift|xcodebuild|make)\b[^|;&\n]*\btest"#) { return ("Ran the tests", "Running the tests") }
        if has(#"git push"#) { return ("Sent the code to GitHub", "Sending the code to GitHub") }
        if has(#"git (commit|merge|rebase|cherry-pick)"#) { return ("Saved the changes", "Saving the changes") }
        if has(#"\b(npm|pnpm|yarn|pip3?|apt(-get)?|cargo|brew) (ci|install|i|add)\b"#) { return ("Installed what it needs", "Installing what it needs") }
        if has(#"\b(npm|pnpm|yarn) run build|\btsc\b|xcodebuild|cargo (build|check)|swift build|gradlew|\bmake\b|vite build|swiftc"#) { return ("Built the app", "Building the app") }
        if has(#"\bsleep \d|\btail -f|--pid="#) { return ("Waited for something slow", "Waiting for something slow") }
        if has(#"\b(sed -i|patch|git apply|tee|cp|mv|mkdir|rm)\b|<<|write_text|\.write\("#) { return ("Changed the code", "Changing the code") }
        if has(#"^\s*(cd [^;&\n]*(;|&&|\n)\s*)*(cat|sed|head|tail|less|ls|find|grep|rg|awk|wc|tree|git (log|show|diff|status|grep|ls-files|branch|fetch))\b"#) { return ("Looked through the code", "Looking through the code") }
        if has(#"\bcurl\b|\bwget\b"#) { return ("Looked something up", "Looking something up") }
        if has(#"\b(python3?|node|ruby|perl)\b"#) { return ("Ran a small script", "Running a small script") }
        return ("Worked on Rocket’s computer", "Working on Rocket’s computer")
    }

    /// Tool steps whose target is better left out (it repeats the verb, or is an id nobody reads).
    public static func showsTarget(tool: String) -> Bool {
        !tool.hasPrefix("milestone_") && !["canvas_list", "canvas_search", "canvas_about", "canvas_tidy"].contains(tool) && tool != "checklist_write"
    }

    /// "Thought 4 times, ran 3 commands, read 4 files": what the run did, counted.
    public static func summary(_ steps: [ChatStep]) -> String? {
        let tools = steps.filter { $0.kind == "tool" }.compactMap(\.name)
        let thoughts = steps.filter { $0.kind == "thought" }.count
        guard !tools.isEmpty || thoughts > 0 else { return nil }
        func n(_ names: Set<String>) -> Int { tools.filter { names.contains($0) }.count }
        func plural(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }
        var parts: [String] = []
        if thoughts > 0 { parts.append("thought " + (thoughts == 1 ? "once" : "\(thoughts) times")) }
        let ran = n(["run_command", "bash"]), read = n(["read_file"]), edited = n(["write_file", "edit_file", "delete_file"])
        let searched = n(["search_files", "list_files", "search_old_messages"]), web = n(["web_search", "web_open"])
        if ran > 0 { parts.append("ran " + plural(ran, "command", "commands")) }
        if read > 0 { parts.append("read " + plural(read, "file", "files")) }
        if edited > 0 { parts.append("edited " + plural(edited, "file", "files")) }
        if searched > 0 { parts.append("searched " + plural(searched, "time", "times")) }
        if web > 0 { parts.append("used the web " + plural(web, "time", "times")) }
        let added = n(["canvas_add"]), removed = n(["canvas_remove"])
        let other = tools.count - ran - read - edited - searched - web - added - removed
        if other > 0 { parts.append(plural(other, "other step", "other steps")) }
        // What happened on the Canvas is always said, never folded into "other steps".
        var canvas: [String] = []
        if added > 0 { canvas.append("added \(added) to the Canvas") }
        if removed > 0 { canvas.append("removed \(removed) from the Canvas") }
        guard let first = parts.first ?? canvas.first else { return nil }
        let head: String = first.prefix(1).uppercased() + String(first.dropFirst())
        let more: [String] = parts.isEmpty ? [] : Array(parts.dropFirst().prefix(3))
        let onCanvas: [String] = parts.isEmpty ? Array(canvas.dropFirst()) : canvas
        return ([head] + more + onCanvas).joined(separator: ", ")
    }

    /// 9s, 1m 12s, 1h 4m.
    public static func duration(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m \(s % 60)s" }
        return "\(s / 3600)h \((s % 3600) / 60)m"
    }
}
