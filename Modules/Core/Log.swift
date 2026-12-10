public import os

/// Journaux unifiés (visibles dans Console.app, sous-système `app.bettercoding`).
public enum Log {
    public static let subsystem = "app.bettercoding"
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let settings = Logger(subsystem: subsystem, category: "settings")
    public static let ai = Logger(subsystem: subsystem, category: "ai")
}
