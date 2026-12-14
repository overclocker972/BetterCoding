import Darwin

/// Processus enfant lancé avec trois canaux de lecture : stdout, stderr et le
/// canal de protocole (descripteur 3 côté enfant).
struct SpawnedProcess: Sendable {
    let pid: pid_t
    let stdout: Int32
    let stderr: Int32
    let proto: Int32
    /// Extrémité d'écriture de stdin, seulement si demandée (processus chaud).
    let stdin: Int32?
}

enum SpawnError: Error, CustomStringConvertible {
    case pipeFailed(Int32)
    case spawnFailed(Int32)

    var description: String {
        switch self {
        case .pipeFailed(let code): "pipe() a échoué : \(String(cString: strerror(code)))"
        case .spawnFailed(let code): "posix_spawn a échoué : \(String(cString: strerror(code)))"
        }
    }
}

/// Lance des processus avec `posix_spawn`.
///
/// - stdin est relié à /dev/null (pas d'`input()` bloquant en mode Live), sauf pour
///   un processus chaud, qui y reçoit son ordre de départ puis le referme ;
/// - seuls les descripteurs 0 à 3 sont hérités (`POSIX_SPAWN_CLOEXEC_DEFAULT`) ;
/// - masque de signaux vide et SIGINT/SIGTERM/SIGPIPE par défaut chez l'enfant ;
/// - l'enfant est chef de son propre groupe de processus : `kill(-pid)` tue aussi
///   tout ce qu'il aurait pu lancer.
enum ProcessSpawner {
    static func spawn(
        executable: String,
        arguments: [String],
        environment: [String: String],
        workingDirectory: String,
        stdinPipe: Bool = false
    ) throws -> SpawnedProcess {
        let input = stdinPipe ? try makePipe() : nil
        let out = try makePipe()
        let err = try makePipe()
        let proto = try makePipe()

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if let input {
            posix_spawn_file_actions_adddup2(&actions, input.read, 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, out.write, 1)
        posix_spawn_file_actions_adddup2(&actions, err.write, 2)
        posix_spawn_file_actions_adddup2(&actions, proto.write, 3)
        posix_spawn_file_actions_addchdir(&actions, workingDirectory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
        )
        posix_spawnattr_setpgroup(&attributes, 0)
        // L'enfant hérite sinon du masque du fil qui le lance : les fils de GCD
        // bloquent SIGINT, et Ctrl-C (interruption d'une cellule) n'arriverait jamais.
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in [SIGINT, SIGTERM, SIGPIPE, SIGHUP, SIGQUIT] { sigaddset(&defaults, signal) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }

        var pid: pid_t = 0
        let result = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        // Côté parent, on ne garde que les extrémités de lecture.
        close(out.write)
        close(err.write)
        close(proto.write)
        if let input {
            close(input.read)
            // Écrire vers un processus mort renvoie EPIPE au lieu de tuer l'app (SIGPIPE).
            _ = fcntl(input.write, F_SETNOSIGPIPE, 1)
        }
        guard result == 0 else {
            if let input { close(input.write) }
            close(out.read)
            close(err.read)
            close(proto.read)
            throw SpawnError.spawnFailed(result)
        }
        return SpawnedProcess(pid: pid, stdout: out.read, stderr: err.read, proto: proto.read, stdin: input?.write)
    }

    /// Tue le processus et tout son groupe.
    static func killGroup(_ pid: pid_t) {
        kill(-pid, SIGKILL)
        kill(pid, SIGKILL)
    }

    private static func makePipe() throws -> (read: Int32, write: Int32) {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { throw SpawnError.pipeFailed(errno) }
        // FD_CLOEXEC : un autre processus lancé en parallèle (terminal…) n'en hérite pas.
        _ = fcntl(fds[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(fds[1], F_SETFD, FD_CLOEXEC)
        return (fds[0], fds[1])
    }
}
