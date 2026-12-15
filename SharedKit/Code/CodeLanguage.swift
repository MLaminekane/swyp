import Foundation

/// Langages reconnus par le mode développeur : détection automatique, mots-clés
/// et commentaires pour la coloration.
public enum CodeLanguage: String, CaseIterable, Sendable {
    case swift, python, javascript, typescript, java, kotlin, c, cpp, csharp, go, rust, ruby, php
    case html, css, sql, shell, json, plain

    public var displayName: String {
        switch self {
        case .swift: "Swift"
        case .python: "Python"
        case .javascript: "JavaScript"
        case .typescript: "TypeScript"
        case .java: "Java"
        case .kotlin: "Kotlin"
        case .c: "C"
        case .cpp: "C++"
        case .csharp: "C#"
        case .go: "Go"
        case .rust: "Rust"
        case .ruby: "Ruby"
        case .php: "PHP"
        case .html: "HTML"
        case .css: "CSS"
        case .sql: "SQL"
        case .shell: "Shell"
        case .json: "JSON"
        case .plain: tr("Texte")
        }
    }

    /// Commentaire de fin de ligne.
    public var lineComment: String? {
        switch self {
        case .python, .ruby, .shell: "#"
        case .sql: "--"
        case .html, .css, .json, .plain: nil
        default: "//"
        }
    }

    /// Commentaire de bloc.
    public var blockComment: (open: String, close: String)? {
        switch self {
        case .html: ("<!--", "-->")
        case .python, .ruby, .shell, .json, .plain: nil
        default: ("/*", "*/")
        }
    }

    /// Les blocs s'ouvrent par « : » (indentation après la ligne).
    public var opensBlockWithColon: Bool { self == .python }

    /// SQL : mots-clés sans tenir compte de la casse.
    var caseInsensitiveKeywords: Bool { self == .sql }

    public var keywords: Set<String> {
        switch self {
        case .swift:
            ["func", "let", "var", "if", "else", "guard", "return", "struct", "class", "enum", "protocol",
             "extension", "import", "for", "in", "while", "switch", "case", "default", "break", "continue",
             "true", "false", "nil", "self", "Self", "init", "throws", "throw", "try", "catch", "do", "async",
             "await", "public", "private", "fileprivate", "internal", "static", "mutating", "some", "any",
             "where", "defer", "repeat", "as", "is", "final", "override", "lazy", "weak", "inout", "actor"]
        case .python:
            ["def", "class", "if", "elif", "else", "for", "while", "return", "import", "from", "as", "with",
             "try", "except", "finally", "raise", "pass", "break", "continue", "lambda", "yield", "in", "is",
             "not", "and", "or", "None", "True", "False", "self", "global", "nonlocal", "async", "await", "del",
             "assert"]
        case .javascript, .typescript:
            Set(["function", "const", "let", "var", "if", "else", "for", "while", "return", "class", "extends",
             "import", "export", "from", "default", "new", "this", "true", "false", "null", "undefined",
             "async", "await", "try", "catch", "finally", "throw", "switch", "case", "break", "continue",
             "typeof", "instanceof", "of", "in", "do", "yield", "static", "get", "set", "super"])
            .union(self == .typescript ? ["interface", "type", "enum", "implements", "public", "private",
                                          "protected", "readonly", "as", "keyof", "namespace", "declare"] : [])
        case .java:
            ["public", "private", "protected", "class", "interface", "extends", "implements", "static", "final",
             "void", "int", "long", "double", "float", "boolean", "char", "byte", "short", "new", "return", "if",
             "else", "for", "while", "do", "switch", "case", "default", "break", "continue", "try", "catch",
             "finally", "throw", "throws", "import", "package", "this", "super", "true", "false", "null",
             "abstract", "enum", "var", "instanceof", "synchronized", "record"]
        case .kotlin:
            ["fun", "val", "var", "class", "object", "interface", "if", "else", "when", "for", "while", "return",
             "import", "package", "true", "false", "null", "this", "super", "is", "as", "in", "private", "public",
             "internal", "override", "open", "data", "sealed", "companion", "suspend", "try", "catch", "throw"]
        case .c, .cpp:
            Set(["int", "char", "float", "double", "void", "long", "short", "unsigned", "signed", "const", "static",
             "struct", "union", "enum", "typedef", "if", "else", "for", "while", "do", "switch", "case",
             "default", "break", "continue", "return", "sizeof", "include", "define", "NULL", "bool", "true",
             "false"])
            .union(self == .cpp ? ["class", "public", "private", "protected", "namespace", "using", "template",
                                   "typename", "new", "delete", "this", "virtual", "override", "auto",
                                   "nullptr", "std", "const_cast", "static_cast"] : [])
        case .csharp:
            ["using", "namespace", "class", "struct", "interface", "public", "private", "protected", "internal",
             "static", "void", "int", "string", "bool", "var", "new", "return", "if", "else", "for", "foreach",
             "in", "while", "switch", "case", "break", "continue", "try", "catch", "finally", "throw", "true",
             "false", "null", "this", "async", "await", "override", "virtual", "readonly", "get", "set"]
        case .go:
            ["package", "import", "func", "var", "const", "type", "struct", "interface", "map", "chan", "if",
             "else", "for", "range", "return", "switch", "case", "default", "break", "continue", "go", "defer",
             "select", "nil", "true", "false", "make", "new", "len", "append", "error", "string", "int"]
        case .rust:
            ["fn", "let", "mut", "const", "static", "struct", "enum", "impl", "trait", "pub", "use", "mod",
             "crate", "self", "Self", "super", "if", "else", "match", "for", "in", "while", "loop", "return",
             "break", "continue", "true", "false", "as", "ref", "move", "async", "await", "where", "dyn", "unsafe"]
        case .ruby:
            ["def", "end", "class", "module", "if", "elsif", "else", "unless", "while", "until", "for", "in",
             "do", "return", "yield", "begin", "rescue", "ensure", "raise", "require", "include", "attr_accessor",
             "self", "nil", "true", "false", "and", "or", "not", "puts", "then", "case", "when"]
        case .php:
            ["function", "class", "public", "private", "protected", "static", "return", "if", "else", "elseif",
             "foreach", "for", "while", "as", "new", "echo", "true", "false", "null", "namespace", "use",
             "extends", "implements", "try", "catch", "throw", "array", "fn", "match"]
        case .sql:
            ["select", "from", "where", "insert", "into", "values", "update", "set", "delete", "create", "table",
             "drop", "alter", "add", "join", "left", "right", "inner", "outer", "on", "group", "by", "order",
             "having", "limit", "offset", "and", "or", "not", "null", "is", "in", "as", "distinct", "primary",
             "key", "foreign", "references", "index", "union", "count", "sum", "avg", "min", "max", "like",
             "between", "case", "when", "then", "else", "end", "asc", "desc", "int", "varchar", "text"]
        case .shell:
            ["if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "case", "esac", "function",
             "return", "export", "local", "echo", "exit", "sudo", "cd", "source"]
        case .css:
            ["important", "px", "em", "rem", "vh", "vw", "auto", "none", "flex", "grid", "block", "inline",
             "absolute", "relative", "solid"]
        case .json:
            ["true", "false", "null"]
        case .html, .plain:
            []
        }
    }

    // MARK: Détection

    /// Langage le plus probable : indice d'une clôture Markdown (```java), sinon signes typiques.
    /// Texte trop peu caractéristique : `.plain`.
    /// Au-delà, seul le début est analysé : le langage se voit dès les premières lignes
    /// (un long fichier coûtait plus de 10 ms à chaque touche).
    static let detectionSample = 3000

    public static func detect(_ text: String) -> CodeLanguage {
        let text = text.utf8.count > detectionSample ? String(text.prefix(detectionSample)) : text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .plain }
        if trimmed.hasPrefix("```") {
            let hint = trimmed.dropFirst(3).prefix { !$0.isWhitespace }
            if let language = fromHint(String(hint)) { return language }
        }
        if trimmed.hasPrefix("<?php") { return .php }
        if trimmed.hasPrefix("#!"), trimmed.contains("sh") { return .shell }
        if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")), trimmed.contains("\":"),
           !trimmed.contains(";"), !trimmed.contains("function") {
            return .json
        }
        var best: (CodeLanguage, Int) = (.plain, 0)
        for (language, signals) in signals {
            var score = 0
            for (pattern, weight) in signals where matches(pattern, in: text, language: language) {
                score += weight
            }
            if score > best.1 { best = (language, score) }
        }
        return best.1 >= 2 ? best.0 : .plain
    }

    /// Indice d'une clôture Markdown ou d'un nom tapé (« js », « c++ »…).
    public static func fromHint(_ hint: String) -> CodeLanguage? {
        switch hint.lowercased() {
        case "swift": .swift
        case "python", "py", "python3": .python
        case "javascript", "js", "jsx", "node": .javascript
        case "typescript", "ts", "tsx": .typescript
        case "java": .java
        case "kotlin", "kt": .kotlin
        case "c", "h": .c
        case "cpp", "c++", "cc", "hpp", "cxx": .cpp
        case "csharp", "c#", "cs": .csharp
        case "go", "golang": .go
        case "rust", "rs": .rust
        case "ruby", "rb": .ruby
        case "php": .php
        case "html", "xml", "svg": .html
        case "css", "scss": .css
        case "sql", "mysql", "postgresql", "sqlite": .sql
        case "sh", "bash", "zsh", "shell": .shell
        case "json": .json
        default: nil
        }
    }

    private static func matches(_ pattern: String, in text: String, language: CodeLanguage) -> Bool {
        language == .sql ? text.range(of: pattern, options: .caseInsensitive) != nil : text.contains(pattern)
    }

    /// Signes caractéristiques et leur poids. Un signe partagé (« let ») pèse peu.
    private static let signals: [(CodeLanguage, [(String, Int)])] = [
        (.swift, [("func ", 2), ("guard ", 3), ("import SwiftUI", 5), ("import Foundation", 4), ("@State", 4),
                  ("-> ", 1), ("let ", 1), ("var ", 1), ("struct ", 1), ("print(", 1), ("nil", 1), ("?? ", 2)]),
        (.python, [("def ", 3), ("elif ", 4), ("import ", 1), ("self.", 1), ("print(", 1), ("None", 2),
                   ("True", 1), ("False", 1), ("):\n", 2), (" in range(", 4), ("__init__", 5)]),
        (.java, [("public class", 4), ("public static void", 5), ("System.out", 5), ("private ", 1),
                 ("new ", 1), ("String[]", 3), ("int[]", 3), ("@Override", 4), ("import java", 5), ("public ", 1)]),
        (.kotlin, [("fun ", 3), ("val ", 2), ("println(", 2), ("data class", 5), ("when (", 2)]),
        (.javascript, [("function ", 2), ("const ", 2), ("=> ", 2), ("console.log", 4), ("document.", 4),
                       ("require(", 3), ("===", 3), ("let ", 1), ("export ", 1)]),
        (.typescript, [(": string", 4), (": number", 4), ("interface ", 2), ("export type", 4), (": boolean", 4),
                       ("const ", 1), ("=> ", 1)]),
        (.c, [("#include", 3), ("printf(", 3), ("int main(", 3), ("malloc(", 4), ("->", 1)]),
        (.cpp, [("std::", 5), ("cout", 4), ("#include <iostream>", 5), ("namespace ", 2), ("template<", 4)]),
        (.csharp, [("using System", 5), ("Console.WriteLine", 5), ("namespace ", 2), ("public void", 2),
                   ("{ get; set; }", 5)]),
        (.go, [("package main", 5), (":= ", 3), ("fmt.", 4), ("func (", 3), ("func main()", 4)]),
        (.rust, [("fn ", 2), ("let mut", 5), ("println!", 5), ("impl ", 3), ("&str", 4), ("Vec<", 3), ("::new(", 2)]),
        (.ruby, [("puts ", 3), ("end\n", 2), ("require '", 3), ("attr_accessor", 5), ("elsif", 5), ("do |", 5)]),
        (.php, [("<?php", 6), ("echo ", 2), ("$this->", 5), ("function ", 1), ("=> $", 3)]),
        (.html, [("<html", 5), ("<div", 4), ("</", 2), ("<body", 5), ("<p>", 3), ("class=\"", 2), ("<span", 3)]),
        (.css, [("px;", 3), ("color:", 2), ("margin:", 3), ("padding:", 3), ("display:", 3), ("font-size:", 3)]),
        (.sql, [("SELECT ", 4), (" FROM ", 3), (" WHERE ", 2), ("INSERT INTO", 5), ("CREATE TABLE", 5), ("JOIN ", 2)]),
        (.shell, [("#!/bin/", 5), ("echo ", 2), ("sudo ", 3), ("fi\n", 4), ("$(", 2), ("done\n", 3), (" | grep", 3)]),
    ]
}
