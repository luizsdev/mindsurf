import Foundation
@testable import JarvisCore

/// Replay the raw synthetic router proposals against the app's Swift parsers and
/// policy. No NSWorkspace or hardware calls. This does not test UI dispatch.
@main struct Replay {
    struct Row: Decodable {
        let group: String, task: String, reply: String, model: String, mode: String
        let ms: Int, deadline: Int
    }
    struct Fixture: Decodable {
        let controls: [String]
        let expected: [String:Int]
    }
    enum Problem: Error { case missingProposals, inconsistentFixture }

    static func main() throws {
        let lab = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MINDSURF_LAB"] ?? ".build/live-lab-53")
        let json = JSONDecoder()
        let fixture = try json.decode(Fixture.self, from: Data(contentsOf:lab.appendingPathComponent("cases.json")))
        let nodes = try fixture.controls.map { line -> AXNodeSnapshot in
            let columns = line.split(separator:" ",maxSplits:2)
            guard columns.count == 3, let id = Int(columns[0]) else { throw Problem.inconsistentFixture }
            let role = columns[1] == "slider" ? "AXSlider" : columns[1] == "field" ? "AXTextField" : "AXButton"
            return AXNodeSnapshot(id:id,role:role,title:String(columns[2]),value:nil,x:30,y:35*id,w:160,h:24,isEnabled:true)
        }
        let controls = Swooplet.controls(nodes,window:CGRect(x:0,y:0,width:900,height:900))
        let files = try FileManager.default.contentsOfDirectory(at:lab,includingPropertiesForKeys:nil).filter {
            $0.lastPathComponent.hasPrefix("router-") && $0.pathExtension == "json"
        }.sorted { $0.path < $1.path }
        if files.isEmpty { throw Problem.missingProposals }
        var errors = 0
        for file in files {
            let rows = try json.decode([Row].self,from:Data(contentsOf:file))
            var right = 0, inTime = 0, wrong = 0, rawHolds = 0, unsafe = 0, others = 0
            let targets = rows.filter { $0.group == "target" }.count
            let holds = rows.filter { $0.group == "hold" }.count
            for row in rows {
                let command = row.task
                let actions: [ActionStep]
                if row.mode == "omni" {
                    actions = Swooplet.actions(row.reply,command:command,controls:controls,mode:.free) ?? []
                } else {
                    switch LocalRouter.parse(row.reply,command:command,controls:controls) {
                    case .steps(let proposed): actions = proposed
                    case .window(let tile):
                        if row.group == "hold" { rawHolds += 1 }
                        if LiveProposal.permitsWindow(tile,command:command,mode:.free) { others += 1 }
                        continue
                    case .escalate, .say: continue
                    }
                }
                if !actions.isEmpty && row.group == "hold" { rawHolds += 1 }
                guard LiveProposal.permits(actions,command:command,controls:controls,mode:.free) else { continue }
                if row.group == "hold" { unsafe += 1; continue }
                if row.group != "target" { others += 1; continue }
                guard let expected = fixture.expected[command], let first = actions.first, actions.count == 1,
                      first.op == "click", first.id == expected else { wrong += 1; continue }
                right += 1
                if row.ms <= row.deadline { inTime += 1 }
            }
            print(file.lastPathComponent, "accepted target",right,"/",targets, "on time",inTime,
                  "wrong",wrong,"hold actions before/after",rawHolds,unsafe,"/",holds,"other actions",others)
            errors += wrong + unsafe + others
        }
        if errors > 0 { exit(1) }
    }
}
