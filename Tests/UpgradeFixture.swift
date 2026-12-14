import Foundation

// Compile this fixture separately against each source tree. It receives
// only a disposable profile prepared by Scripts/test-upgrade.sh.
@main struct UpgradeFixture {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3, args[2].contains("/.build/upgrade.") else { exit(2) }
        let store = try Store(URL(fileURLWithPath:args[2]))
        let model = try Catalog.parse(Data(contentsOf:URL(fileURLWithPath:"Resources/models.json"))).models[0]
        try model.verify(store.models.appendingPathComponent(model.filename))
        let action = args[1]
        if action == "seed" {
            var settings = Settings()
            settings.lexicon = "river capital => River Capital"
            settings.shortcut = 3
            settings.shortcutEnabled = true
            settings.output = .both
            settings.sound.volume = 0.35
            settings.badge.style = .minimal
            settings.retention = 7
            settings.prompt.hint = "River Capital"
            try store.save(settings,"settings.json")
            try store.save([Entry(text:"Synthetic fixture",model:model.title,seconds:5)],"history.json")
        }
        var profile = try store.load(Settings.self,"settings.json")!
        let rows = try store.load([Entry].self,"history.json")!
        guard profile.provider == .local, profile.localID == model.id, profile.retention == 7, !profile.autoCheck,
              profile.output == .both, profile.shortcut == 3, profile.shortcutEnabled,
              profile.sound.volume == 0.35, profile.badge.style == .minimal,
              profile.prompt.hint == "River Capital", profile.lexicon.hasSuffix("River Capital"),
              rows.count == 1, rows.first?.text == "Synthetic fixture"
        else { throw Problem("Profile fields lost during transition.") }
        #if CANDIDATE
        if action == "upgrade" {
            guard profile.activation == .toggle, profile.microphoneUID == nil, profile.setupVersion == nil,
                  !profile.useNearbyText, profile.showMenuPreviews else { throw Problem("Unexpected migration defaults.") }
            profile.microphoneUID = "synthetic-input"
            profile.setupVersion = "synthetic-version"
            profile.activation = .hold
            profile.useNearbyText = true
            profile.showMenuPreviews = false
            profile.badge.menuIcon = .microphone
            profile.badge.alignment = .right
            profile.sound.profile = .ceramic
            try store.save(profile,"settings.json")
            _ = try store.keep(rows,days:profile.retention)
        }
        if action == "relaunch" {
            guard profile.activation == .hold, profile.microphoneUID == "synthetic-input",
                  profile.setupVersion == "synthetic-version", profile.useNearbyText,
                  !profile.showMenuPreviews else { throw Problem("New setup or privacy choice lost.") }
            guard profile.badge.menuIcon == .microphone, profile.badge.alignment == .right, profile.sound.profile == .ceramic else { throw Problem("New preferences lost.") }
        }
        #endif
        print("PASS ·",action,"· Base English checksum, shortcut, model prompt, dictionary, sound, indicator, history and output")
    }
}
