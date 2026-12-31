import Testing
@testable import JarvisCore

@Suite struct FreefallInstantTests {
    private func parse(_ text: String, last: LiveScrollDirection? = nil, recent: Bool = false) -> LiveScrollParseResult? {
        WakeAndSTTManager.parseLiveScroll(from: text, lastDirection: last, inScrollFlow: recent)
    }

    @Test func repeatsNeedARecentDirectionAndTheWholeCommand() {
        for (phrase, magnitude) in [("once more", LiveScrollMagnitude.normal), ("one more time", .normal),
                                    ("scroll more", .normal), ("another one", .normal), ("another", .normal),
                                    ("de novo", .normal), ("mais uma vez", .normal), ("continue rolando", .normal),
                                    ("a wee bit more", .small), ("um pouquinho mais", .small), ("mais um pouco", .small),
                                    ("one more full screen", .large), ("another page", .large), ("next page", .large),
                                    ("mais uma página", .large), ("próxima tela", .large)] {
            let expected = [LiveScrollStep(direction: .up, magnitude: magnitude)]
            #expect(parse(phrase, last: .up, recent: true)?.steps == expected, "\(phrase)")
            #expect(parse(phrase, last: .up) == nil, "\(phrase)")
            #expect(parse(phrase, recent: true) == nil, "\(phrase)")
            #expect(FollowUp.scroll(phrase, last: nil) == nil, "\(phrase)")
            #expect(FollowUp.scroll(phrase, last: .up) == expected, "\(phrase)")
        }
        #expect(parse("once more", last: .left, recent: true)?.steps.first?.direction == .left)
        for phrase in ["more details", "again and send", "another one for me", "mais uma vez e envie", "próxima página do contrato",
                       "up to you", "scroll more and buy", "“scroll down”", "não role para baixo", "scroll\ndown", "scroll right now"] {
            #expect(parse(phrase, last: .down, recent: true) == nil, "\(phrase)")
            #expect(FollowUp.scroll(phrase, last: .down) == nil, "\(phrase)")
        }
    }

    @Test func pageAndStepAmountsAreBounded() {
        for (phrase, direction, magnitude, count) in [
            ("move up by half of a screen", LiveScrollDirection.up, LiveScrollMagnitude.normal, 1),
            ("go down four whole pages", .down, .large, 4), ("scroll up by 2 full screens", .up, .large, 2),
            ("scroll down 3 lines", .down, .small, 3), ("scroll up by 2 times", .up, .normal, 2),
            ("Por favor, role para baixo duas páginas.", .down, .large, 2), ("desça três páginas", .down, .large, 3),
            ("suba meia tela", .up, .normal, 1), ("role um pouco para cima", .up, .small, 1),
            ("rolar para a direita", .right, .normal, 1), ("role até o fim", .down, .extreme, 1)
        ] {
            let steps = Array(repeating: LiveScrollStep(direction: direction, magnitude: magnitude), count: count)
            #expect(parse(phrase) == LiveScrollParseResult(steps: steps, isPureScroll: true), "\(phrase)")
        }
        for phrase in ["scroll down 0", "scroll down by 5 pages", "scroll up -2 lines", "scroll down 2.5 times",
                       "scroll up 4 pages and more", "role para baixo 12 páginas", "move up a folder", "go down to the store"] {
            #expect(parse(phrase) == nil, "\(phrase)")
        }
    }

    @Test func browserChordsStayScopedAcrossLanguages() {
        for (phrase, keys) in [("Show the find", ["cmd", "f"]), ("¡Volver!", ["cmd", "["]),
                               ("Actualizar esta página", ["cmd", "r"]), ("a new tab", ["cmd", "t"]),
                               ("Você pode abrir uma nova aba?", ["cmd", "t"]), ("voltar uma página", ["cmd", "["]),
                               ("Avançar uma página", ["cmd", "]"]), ("atualize esta página, por favor", ["cmd", "r"]),
                               ("localizar nesta pa\u{301}gina", ["cmd", "f"]), ("trocar para a próxima aba", ["ctrl", "tab"]),
                               ("ir para aba anterior", ["ctrl", "shift", "tab"])] {
            #expect(InstantBrowser.keys(for: phrase, browser: true) == keys, "\(phrase)")
            #expect(InstantBrowser.keys(for: phrase, browser: false) == nil)
        }
        for phrase in ["forward", "back to mail", "voltar para o e-mail", "abra uma nova aba e pague", "find my password",
                       "não atualize a página", "abra\numa nova aba", "‘voltar’", "digite nova aba", "avançar se puder"] {
            #expect(InstantBrowser.action(for: phrase) == nil, "\(phrase)")
        }
        #expect(EasyRequest.browserTabNumber("trocar para a terceira aba") == 3)
        #expect(EasyRequest.browserTabNumber("“aba 3”") == nil)
    }
}
