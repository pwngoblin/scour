// Built-in indicators for well-documented macOS adware / malware persistence.
// Deliberately conservative: specific paths and labels only, no broad wildcards.
// Extend locally via ~/Library/Application Support/Scour/signatures.json (same schema).
enum BuiltinSignatures {
    static let json = #"""
    {
      "version": "2026.11.14",
      "families": [
        { "name": "OSX.SilverSparrow", "severity": "high",
          "paths": ["~/Library/._insu", "/tmp/agent.sh", "/tmp/version.json", "/tmp/version.plist",
                    "~/Library/Application Support/agent_updater", "~/Library/Application Support/verx_updater",
                    "~/Library/LaunchAgents/verx.plist", "~/Library/LaunchAgents/init_verx.plist"],
          "labels": ["init_verx", "verx"] },
        { "name": "OSX.Keydnap", "severity": "high",
          "paths": ["~/Library/Application Support/com.apple.iCloud.sync.daemon",
                    "~/Library/LaunchAgents/com.apple.iCloud.sync.daemon.plist"] },
        { "name": "OSX.Flashback", "severity": "high",
          "paths": ["~/.MacOSX/environment.plist", "~/Library/LaunchAgents/com.java.update.plist"],
          "labels": ["com.java.update"] },
        { "name": "OSX.Genieo (adware)", "severity": "medium",
          "paths": ["/Applications/Genieo.app", "/Applications/InstallMac.app", "/Applications/Uninstall Genieo.app",
                    "~/Library/Application Support/com.genieoinnovation.macextension",
                    "/Library/LaunchAgents/com.genieo.engine.plist", "/Library/LaunchAgents/com.genieo.completer.update.plist",
                    "/Library/LaunchDaemons/com.genieoinnovation.macextension.client.plist",
                    "/Library/PrivilegedHelperTools/com.genieoinnovation.macextension.client",
                    "~/Library/LaunchAgents/com.genieo.*.plist", "~/Library/LaunchAgents/com.genieoinnovation.*.plist"],
          "labels": ["com.genieo.*", "com.genieoinnovation.*"],
          "bundleIDs": ["com.genieoinnovation.Installer", "com.genieo.Genieo"] },
        { "name": "OSX.VSearch / Conduit (adware)", "severity": "medium",
          "paths": ["/Library/LaunchAgents/com.vsearch.agent.plist", "/Library/LaunchDaemons/com.vsearch.daemon.plist",
                    "/Library/LaunchDaemons/com.vsearch.helper.plist", "/Library/LaunchDaemons/Jack.plist",
                    "/Library/PrivilegedHelperTools/Jack", "/Library/Application Support/VSearch",
                    "/Library/LaunchAgents/com.conduit.loader.agent.plist", "/Library/LaunchDaemons/com.conduit.loader.helper.plist",
                    "~/Library/Internet Plug-Ins/ConduitNPAPIPlugin.plugin", "~/Library/Internet Plug-Ins/TroviNPAPIPlugin.plugin"],
          "labels": ["com.vsearch.*", "com.conduit.loader.*", "Jack"] },
        { "name": "MacKeeper (PUP)", "severity": "medium",
          "paths": ["/Applications/MacKeeper.app", "~/Library/LaunchAgents/com.mackeeper.*.plist",
                    "~/Library/LaunchAgents/com.zeobit.MacKeeper.Helper.plist",
                    "/Library/LaunchDaemons/com.mackeeper.*.plist", "/Library/PrivilegedHelperTools/com.mackeeper.*",
                    "~/Library/Application Support/MacKeeper Helper"],
          "labels": ["com.mackeeper.*", "com.zeobit.MacKeeper.*"],
          "bundleIDs": ["com.mackeeper.MacKeeper", "com.zeobit.MacKeeper"] },
        { "name": "Advanced Mac Cleaner (PUP)", "severity": "medium",
          "paths": ["/Applications/Advanced Mac Cleaner.app", "~/Library/LaunchAgents/com.pcv.hlpramc.plist",
                    "~/Library/Application Support/amc"],
          "labels": ["com.pcv.hlpramc"],
          "bundleIDs": ["com.pcv.amc"] },
        { "name": "Mac Auto Fixer / Mac Tonic (PUP)", "severity": "medium",
          "paths": ["/Applications/Mac Auto Fixer.app", "/Applications/Mac Tonic.app",
                    "~/Library/LaunchAgents/com.maf.*.plist", "~/Library/LaunchAgents/com.mactonic.*.plist"],
          "labels": ["com.maf.*", "com.mactonic.*"] },
        { "name": "OSX.Adload (generic persistence)", "severity": "high",
          "paths": ["~/Library/Application Support/.*/Services/com.*.service.app",
                    "/Library/Application Support/.*/Services/com.*.service.app"] },
        { "name": "OSX.Shlayer (dropper staging)", "severity": "high",
          "paths": ["/private/tmp/*/Player_*.app", "/private/tmp/*/Installer.app/Contents/Resources/enc"] }
      ]
    }
    """#
}
