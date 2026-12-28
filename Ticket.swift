import Foundation

struct Ticket: Decodable, Sendable {
    let title: String
    let body: String

    struct LoginRequired: Error {
        let origin: String
        let rejected: Bool
    }

    /// home부터는 자체 검사에서 실제 ego lite와 키체인을 쓰지 않기 위한 인자이다.
    static func read(_ url: URL, login: Login? = nil,
                     home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                     running: () -> Bool = egoRunning,
                     load: (String) throws -> Login? = { try Login.load(origin: $0) },
                     save: (Login, String) throws -> Void = { try $0.save(origin: $1) },
                     label: String = "Orch 티켓") async throws -> Ticket {
        func failure(_ message: String) -> NSError {
            NSError(domain: "Orch.Ticket", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard ["https", "http"].contains(url.scheme?.lowercased()), url.host?.isEmpty == false,
              url.user == nil, url.password == nil else {
            throw failure("http:// 또는 https://로 시작하는 티켓 주소를 입력해 주세요.")
        }
        let scheme = url.scheme!.lowercased(), host = url.host!.lowercased()
        let port = url.port.flatMap { $0 == (scheme == "https" ? 443 : 80) ? nil : ":\($0)" } ?? ""
        let origin = "\(scheme)://\(host)\(port)"
        let originJSON = String(decoding: try JSONEncoder().encode(origin), as: UTF8.self)
        let polarion = url.path.lowercased().hasPrefix("/polarion")
        let target = String(decoding: try JSONEncoder().encode(url.absoluteString), as: UTF8.self)
        let probe = extract.replacingOccurrences(of: "EXPECTED_ORIGIN", with: originJSON)
            .replacingOccurrences(of: "TICKET_URL", with: target)
        let manual = failure("이 사이트는 ego lite에서 직접 로그인한 뒤 다시 가져와 주세요. ego lite는 Chrome과 로그인을 따로 저장하므로 사이트마다 처음 한 번은 로그인해야 합니다.")
        let files = FileManager.default
        let program = home + "/.local/bin/ego-browser"
        guard files.isExecutableFile(atPath: program) else {
            throw failure("ego-browser를 찾지 못했습니다. ego lite를 설치한 뒤 다시 시도해 주세요.")
        }
        // The page cannot know this name, so it also marks the line that holds our result.
        let space = "\(label) \(UUID().uuidString)"
        let name = String(decoding: try JSONEncoder().encode(space), as: UTF8.self)
        func browser(_ script: String, seconds: Double = 15, secret: Bool = false, stops: Bool = true) throws -> Data {
            // ego-browser starts ego lite when it is closed, which can bring its window to the front.
            guard running() else { throw failure("ego lite가 꺼져 있습니다. ego lite를 실행한 뒤 다시 시도해 주세요.") }
            if stops { try Task.checkCancellation() }
            let task = Process(), input = Pipe()
            let outputURL = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try Data().write(to: outputURL)
            let file = try FileHandle(forWritingTo: outputURL)
            defer { try? file.close(); try? files.removeItem(at: outputURL) }
            task.executableURL = URL(fileURLWithPath: program)
            task.arguments = ["nodejs"]
            task.standardInput = input
            task.standardOutput = file
            task.standardError = secret ? FileHandle.nullDevice : file   // 오류 출력에 스크립트의 일부가 들어갈 수 있다.
            // The script can hold credentials: pass it only through stdin, never in arguments, the environment or files.
            let writer = input.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            try task.run()
            let end = Date() + seconds
            // Without the leading statement, "await (" is parsed as a plain script and fails with "await is not defined".
            try? writer.write(contentsOf: Data("await null; const result = await (async () => { \(script) })(); console.log(\(name) + (typeof result === 'string' ? result : JSON.stringify(result)));".utf8))
            try? writer.close()
            var killAt: Date?
            while task.isRunning {
                if let killAt {
                    if Date() > killAt { kill(task.processIdentifier, SIGKILL) }
                } else if Date() > end || (stops && Task.isCancelled) {
                    task.terminate()
                    killAt = Date() + 2
                }
                usleep(20_000)
            }
            if stops { try Task.checkCancellation() }
            let output = String(decoding: try Data(contentsOf: outputURL), as: UTF8.self)
            if task.terminationStatus == 0, let line = output.split(separator: "\n").last(where: { $0.hasPrefix(space) }) {
                return Data(line.dropFirst(space.count).utf8)
            }
            if output.contains("has appeared") {
                throw failure("이 사이트가 권한 요청이나 프록시 로그인 같은 확인 창을 띄워서 읽지 못했습니다. ego lite에서 이 사이트를 열어 확인 창에 답한 뒤 다시 가져와 주세요.")
            }
            // ego lite blocks some sites itself, for example one that goes from https back to http.
            if output.contains("page.goto failed: net::ERR_BLOCKED_BY_CLIENT") {
                throw failure("ego lite가 이 주소로 연결하는 것을 막았습니다. http로 연결되는 사이트는 보안 연결이 아니어서 막힐 수 있습니다. ego lite에서 이 주소를 직접 열어 안내를 확인한 뒤 다시 가져와 주세요.")
            }
            if output.contains("Failed to start ego lite") || output.contains("Failed to connect") {
                throw failure("ego lite에 연결하지 못했습니다. ego lite가 실행 중인지 확인해 주세요.")
            }
            throw failure("티켓을 열지 못했습니다. ego lite에서 주소와 접근 권한을 확인해 주세요.")
        }
        let page = "(await useTaskSpace(\(name))).page('p1')"
        let open = "await \(page).goto(\(target), {waitUntil: 'domcontentloaded', timeout: 30000}); return 'opened';"
        try Task.checkCancellation()
        // Runs on success, error, cancellation and timeout. A space the user has taken over stays open,
        // but ego lite also hands a space to the user by itself when the page asks for a browser permission.
        // Closing a tab while that request is pending hands the space back and ends the script, so only finish it then.
        let close = """
            const s = (await listTaskSpaces()).find(s => s.name === \(name));
            if (s?.ownership === 'agent') {
                const task = await useTaskSpace(\(name));
                // Killing ego-browser can leave our first tab as 'unknown', which finish keeps as the user's, so close it first.
                if ((await task.tabs()).some(t => t.label === 'p1' && t.openedBy === 'unknown')) await task.page('p1').close().catch(() => {});
                await task.finish({keep: []});
            }
            else if (s?.ownership === 'agentDelegatedToUser') {
                try { await (await useTaskSpace(\(name))).page('p1').evaluate(() => 1); }
                catch (e) { if (String(e.message).includes('has appeared')) await (await takeOverTaskSpace(\(name))).finish({keep: []}); }
            }
            return 'closed';
            """
        // A permission request can show up during the first try, which the second one then handles.
        defer { if (try? browser(close, seconds: 5, stops: false)) == nil { _ = try? browser(close, seconds: 5, stops: false) } }
        // Killing ego-browser while it creates the space leaves an 'unknown' tab, so this step is not cancelled.
        _ = try browser("await createTaskSpace(\(name)); return 'ready';", stops: false)
        _ = try browser(open, seconds: 45)
        var submitted = false
        let attempts = polarion ? 20 : 6
        var previous: Data?
        for attempt in 0..<attempts {
            try Task.checkCancellation()
            let data = try browser("return await \(page).evaluate(\(probe));")
            switch String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) {
            case "manual": throw manual
            case "login":
                guard scheme == "https" || host == "127.0.0.1" else { throw manual }
                guard !submitted else { throw LoginRequired(origin:origin, rejected:true) }
                guard let account = try login ?? load(origin) else {
                    throw LoginRequired(origin:origin, rejected:false)
                }
                try Task.checkCancellation()
                // An isolated world keeps functions the page has replaced from seeing the password before the origin check.
                let values = try [account.username, account.password].map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
                let expression = String(decoding: try JSONEncoder().encode("(\(form))(\(originJSON), \(values[0]), \(values[1]))"), as: UTF8.self)
                let result = try browser("""
                    const page = \(page);
                    const {frameTree} = await page.cdp('Page.getFrameTree');
                    const {executionContextId} = await page.cdp('Page.createIsolatedWorld', {frameId: frameTree.frame.id});
                    const {result} = await page.cdp('Runtime.evaluate', {expression: \(expression), contextId: executionContextId, returnByValue: true});
                    return result.value;
                    """, secret: true)
                guard String(decoding:result,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) == "submitted" else { throw manual }
                submitted = true
                try await Task.sleep(nanoseconds: 900_000_000)
                _ = try browser(open, seconds: 45)
            case "error": throw failure("티켓을 볼 수 없습니다. 주소와 접근 권한을 확인해 주세요.")
            case "long": throw failure("본문이 너무 깁니다. 필요한 부분만 복사해 붙여 넣어 주세요.")
            case "wait": previous = nil
            default:
                if let ticket = try? JSONDecoder().decode(Ticket.self, from: data) {
                    // Polarion renders the individual fields in several passes.
                    if polarion && previous != data {
                        previous = data
                        try await Task.sleep(nanoseconds: 650_000_000)
                        continue
                    }
                    try Task.checkCancellation()
                    if submitted, let login { try save(login, origin) }
                    return ticket
                }
                throw failure("티켓을 읽지 못했습니다. 본문을 복사해 붙여 넣어 주세요.")
            }
            if attempt + 1 < attempts { try await Task.sleep(nanoseconds: 650_000_000) }
        }
        if polarion { throw failure("Polarion에서 티켓 번호와 본문을 확인하지 못했습니다. 개별 작업 항목의 주소를 입력해 주세요.") }
        throw failure("티켓 본문을 찾지 못했습니다. 잠시 후 다시 시도하거나 직접 붙여 넣어 주세요.")
    }

    // NSRunningApplication does not find apps from a shell session without a screen, so ask pgrep.
    static func egoRunning() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-U", String(getuid()), "-xq", "ego lite"]
        guard (try? task.run()) != nil else { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    private static let form = #"""
    (origin, username, password) => {
        if (location.origin !== origin) return 'manual';
        const inputs = [...document.querySelectorAll('input')].filter(e => e.getClientRects().length && !e.disabled && !e.readOnly);
        const passwords = inputs.filter(e => e.type === 'password');
        const pass = passwords[0], form = pass?.form;
        if (passwords.length !== 1 || pass.autocomplete === 'new-password' || !form ||
            form.method !== 'post' || new URL(form.action).origin !== origin ||
            form.querySelector('[autocomplete=one-time-code]')) return 'manual';
        const users = inputs.filter(e => e.form === form && ['email','text','tel'].includes(e.type));
        if (users.length !== 1) return 'manual';
        if (!username) return 'login';
        users[0].value = username;
        pass.value = password;
        form.requestSubmit();
        return 'submitted';
    }
    """#

    private static let extract = #"""
    () => {
        const visible = selector => [...document.querySelectorAll(selector)].find(e => e.getClientRects().length && getComputedStyle(e).visibility === 'visible');
        if (location.origin !== EXPECTED_ORIGIN || visible('[autocomplete=one-time-code]')) return 'manual';
        if (visible('input[type=password]')) return (\#(form))(EXPECTED_ORIGIN);
        if (/\/(login|signin|sign-in|mfa|sso)([./]|$)/i.test(location.pathname)) return 'manual';
        if (!/^https?:$/.test(location.protocol) || performance.getEntriesByType('navigation')[0]?.responseStatus >= 400) return 'error';
        const requested = new URL(TICKET_URL);
        if (/^\/polarion/i.test(requested.pathname)) {
            const id = new URLSearchParams(requested.hash.split('?')[1]).get('id') || requested.searchParams.get('id');
            if (!id) return 'wait';
            const prefix = id + ' - ';
            const heading = [...document.querySelectorAll('a.polarion-Hyperlink')]
                .find(e => e.getClientRects().length && e.innerText.trim().startsWith(prefix));
            const title = heading?.innerText.trim() || document.title.split(' < ')[0].trim();
            if (!title.startsWith(prefix) || !title.slice(prefix.length).trim()) return 'wait';
            // 항목의 이름과 종류는 프로젝트마다 다르므로 화면에 보이는 항목을 나온 순서대로 읽는다.
            const clean = text => (text || '').replace(/\u00a0/g,' ').trim();
            const shown = [...document.querySelectorAll('[id^="FIELD_"]')].filter(e => e.getClientRects().length && !e.parentElement.closest('[id^="FIELD_"]'));
            const labelOf = field => {
                const near = [document.getElementById(field.getAttribute('aria-labelledby')), document.querySelector(`label[for="${CSS.escape(field.id)}"]`),
                              field.previousElementSibling, field.closest('td')?.previousElementSibling];
                const texts = [field.getAttribute('aria-label'), ...near.filter(e => e && !e.matches('[id^="FIELD_"]') && !e.querySelector('[id^="FIELD_"]')).map(e => e.innerText)];
                return texts.map(t => clean(t).replace(/\s*:$/,'')).find(t => t && t.length <= 60 && !t.includes('\n')) || field.id.slice('FIELD_'.length);
            };
            const sections = [];
            for (const field of shown) {
                const text = clean(field.innerText);
                if (/^(loading|불러오는 중|로딩 중)[.… ]*$/i.test(text)) return 'wait';
                if (!text || /^(n\/?a|없음|-)$/i.test(text) || [title, title.slice(prefix.length).trim(), id].includes(text)) continue;
                sections.push(`[${labelOf(field)}]\n${text}`);
            }
            if (!sections.length) return 'wait';
            const body = sections.join('\n\n');
            return body.length > 100000 ? 'long' : {title,body};
        }
        const summary = visible('#summary-val, [data-testid$="summary.heading"]');
        const description = visible('#description-val, [data-testid$="description.rich-text"]');
        const content = description || (!summary && (visible('article') || visible('main, [role=main]') || document.body));
        const body = content?.innerText?.trim();
        if (!body || /^(loading|불러오는 중|로딩 중)[.… ]*$/i.test(body) || /^open(?:\.\.\.|…)\s+search\b/i.test(body) || visible('[aria-busy=true]') === content) return 'wait';
        if (body.length > 100000) return 'long';
        const title = (summary || visible('h1'))?.innerText.trim() || document.title.trim() || body.split('\n')[0];
        return {title: title.slice(0, 200), body};
    }
    """#
}

#if TICKET_CHECK
/// 검사가 실패해서 끝나기 전에 검사가 만든 것을 지운다.
private var cleanup: () -> Void = {}
/// 검사가 실패하면 비정상 종료 보고서를 남기지 않고 정리한 뒤 끝낸다.
private func precondition(_ ok: @autoclosure () -> Bool, _ note: @autoclosure () -> String = "", line: UInt = #line) {
    guard !ok() else { return }
    print("실패 \(line)행 \(note())"); cleanup(); exit(1)
}
private func preconditionFailure(_ note: String, line: UInt = #line) -> Never { precondition(false, note, line: line); exit(1) }

@main private enum TicketCheck {
    /// 이번 검사가 만드는 작업 공간 이름의 앞부분. 다른 세션의 공간과 섞이지 않는다.
    static let label = "Orch 검사 \(UUID().uuidString.prefix(8))"

    /// 결과를 문자열로 바꾼다. 키체인 대신 항상 인자로 받은 load와 save를 쓴다.
    static func outcome(_ address: String, home: String, login: Login? = nil, running: () -> Bool = { true },
                        load: (String) throws -> Login? = { _ in nil },
                        save: (Login, String) throws -> Void = { _, _ in }) async -> (ticket: Ticket?, message: String) {
        do {
            return (try await Ticket.read(URL(string: address)!, login: login, home: home, running: running, load: load, save: save, label: label), "")
        } catch let required as Ticket.LoginRequired {
            return (nil, "LoginRequired \(required.rejected)")
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    static func main() async throws {
        setvbuf(stdout, nil, _IOLBF, 0)   // 실패해서 끝나도 그때까지의 통과 출력이 남는다.
        try await fake()
        // NSHomeDirectoryForUser and homeDirectory(forUser:) return CFFIXED_USER_HOME, so ask the password database.
        let home = String(cString: getpwuid(getuid()).pointee.pw_dir)
        guard Ticket.egoRunning(), FileManager.default.isExecutableFile(atPath: home + "/.local/bin/ego-browser") else {
            print("ego lite가 꺼져 있거나 ego-browser가 없어 브라우저 검사를 하지 못함")
            exit(2)
        }
        do { try await real(home) } catch { preconditionFailure("\(error)") }
        print("티켓 읽기, 로그인, 취소와 작업 공간 정리 검사 통과")
    }

    /// ego-browser를 가짜 셸 스크립트로 바꿔서 하는 검사
    static func fake() async throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent("orch-ticket-check-\(UUID().uuidString)")
        let bin = home.appendingPathComponent(".local/bin")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: home) }
        cleanup = { try? files.removeItem(at: home) }
        let address = "https://tickets.invalid/1", password = UUID().uuidString

        let missing = await outcome(address, home: home.path).message
        precondition(missing.contains("ego-browser를 찾지 못했습니다"), missing)

        let program = bin.appendingPathComponent("ego-browser")
        try #"""
        #!/bin/sh
        d=$(dirname "$0")
        echo "$@" >> "$d/args"
        env >> "$d/env"
        input=$(cat)
        name=$(printf '%s' "$input" | grep -o 'Orch 검사 [0-9A-F]* [0-9A-F-]*' | head -n 1)
        case "$input" in
            *'createIsolatedWorld'*) [ /dev/fd/2 -ef /dev/null ] || : > "$d/leaked"; : > "$d/submitted"; printf '%s' "$input" >&2; printf '%s' "$input"; exit 1 ;;
        esac
        printf '%s\n' "$input" >> "$d/stdin"
        case "$input" in
            *'createTaskSpace('*) echo "${name}ready" ;;
            *'.goto('*)
                if [ -e "$d/blocked" ]; then echo 'Error: page.goto failed: net::ERR_BLOCKED_BY_CLIENT' >&2; exit 1; fi
                if [ -e "$d/stubborn" ]; then trap '' TERM; : > "$d/hanging"; exec sleep 30; fi
                echo "${name}opened" ;;
            *'finish({keep'*) echo "${name}closed" ;;
            *) echo "${name}login" ;;
        esac
        """#.write(to: program, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)

        let off = await outcome(address, home: home.path, running: { false }).message
        precondition(off.contains("ego lite가 꺼져 있습니다"), off)
        precondition(!files.fileExists(atPath: bin.appendingPathComponent("args").path))

        // 읽는 도중에 꺼지면 그 뒤로는 실행하지 않는다.
        let record = bin.appendingPathComponent("stdin")
        var calls = 0
        let stopped = await outcome(address, home: home.path, running: { calls += 1; return calls == 1 }).message
        precondition(stopped.contains("ego lite가 꺼져 있습니다"), stopped)
        let ran = try String(contentsOf: record, encoding: .utf8)
        precondition(ran.contains("createTaskSpace(") && !ran.contains(".goto(") && !ran.contains("finish({keep"), ran)
        try files.removeItem(at: record)

        let marker = bin.appendingPathComponent("blocked")
        try Data().write(to: marker)
        let blocked = await outcome(address, home: home.path).message
        precondition(blocked.contains("ego lite가 이 주소로 연결하는 것을 막았습니다"), blocked)
        try files.removeItem(at: marker)
        try files.removeItem(at: record)

        let failed = await outcome(address, home: home.path, login: Login(username: "user", password: password)).message
        precondition(failed.contains("티켓을 열지 못했습니다") && !failed.contains(password), failed)
        precondition(files.fileExists(atPath: bin.appendingPathComponent("submitted").path))
        precondition(!files.fileExists(atPath: bin.appendingPathComponent("leaked").path), "leaked")
        for record in ["args", "env", "stdin"] {
            let text = try String(contentsOf: bin.appendingPathComponent(record), encoding: .utf8)
            precondition(!text.contains(password), record)
        }
        let scripts = try String(contentsOf: bin.appendingPathComponent("stdin"), encoding: .utf8)
        precondition(scripts.contains("finish({keep: []})"))
        for item in try files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil) {
            guard let data = try? Data(contentsOf: item) else { continue }
            precondition(data.range(of: Data(password.utf8)) == nil, item.path)
        }

        // SIGTERM을 무시해도 취소하면 곧 끝난다.
        try files.removeItem(at: record)
        try Data().write(to: bin.appendingPathComponent("stubborn"))
        let reading = Task {
            try await Ticket.read(URL(string: address)!, home: home.path, running: { true }, load: { _ in nil }, save: { _, _ in }, label: label)
        }
        let limit = Date() + 15
        while !files.fileExists(atPath: bin.appendingPathComponent("hanging").path) {
            precondition(Date() < limit, "가짜 스크립트가 시작되지 않음")
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let start = Date()
        reading.cancel()
        do {
            _ = try await reading.value
            preconditionFailure("취소되지 않음")
        } catch {
            precondition(error is CancellationError, "\(error)")
        }
        let seconds = Date().timeIntervalSince(start)
        precondition(seconds < 10, "SIGTERM 무시: \(seconds)초")
        let cleaned = try String(contentsOf: record, encoding: .utf8)
        precondition(cleaned.contains("finish({keep: []})"), "취소 뒤 정리 스크립트가 실행되지 않음")
        print("가짜 스크립트 검사 통과, SIGTERM을 무시하는 스크립트는 \(String(format: "%.2f", seconds))초 만에 끝남")
    }

    /// 실제 ego lite와 로컬 서버로 하는 검사
    static func real(_ home: String) async throws {
        struct Space: Decodable { let name: String; let ownership: String }
        /// 검사가 직접 실행하는 ego-browser. 스크립트가 돌려준 값을 JSON으로 받는다.
        @discardableResult func ego(_ script: String) throws -> Data {
            let task = Process(), input = Pipe(), output = Pipe()
            task.executableURL = URL(fileURLWithPath: home + "/.local/bin/ego-browser")
            task.arguments = ["nodejs"]
            task.standardInput = input
            task.standardOutput = output
            try task.run()
            try input.fileHandleForWriting.write(contentsOf: Data("await null; const result = await (async () => { \(script) })(); console.log('RESULT' + JSON.stringify(result ?? null));".utf8))
            try input.fileHandleForWriting.close()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            task.waitUntilExit()
            guard let line = text.split(separator: "\n").last(where: { $0.hasPrefix("RESULT") }) else { throw CocoaError(.executableRuntimeMismatch) }
            return Data(line.dropFirst(6).utf8)
        }
        func spaces() throws -> [Space] { try JSONDecoder().decode([Space].self, from: ego("return await listTaskSpaces();")) }
        func mine() throws -> [Space] { try spaces().filter { $0.name.hasPrefix(label) } }
        func clean(_ step: String) throws {
            let left = try mine()
            precondition(left.isEmpty, "\(step) 뒤 남은 공간 \(left.map { "\($0.name) \($0.ownership)" })")
        }
        // 이 공간은 티켓을 읽는 동안 그대로 남아 있어야 한다.
        let other = "Orch 다른 공간 \(UUID().uuidString)"
        cleanup = {
            _ = try? ego("for (const s of await listTaskSpaces()) { if (!s.name.startsWith('\(label)') && s.name !== '\(other)') continue; const task = s.ownership === 'agent' ? await useTaskSpace(s.name) : s.ownership === 'agentDelegatedToUser' ? await takeOverTaskSpace(s.name) : await claimTaskSpace(s.name); await task.finish({keep: []}); }")
        }
        try ego("await createTaskSpace('\(other)');")

        let cookie = "orch_check_\(UUID().uuidString)"
        // 따옴표, 역슬래시, 줄 구분 문자 등이 입력 칸까지 그대로 가는지 함께 확인한다.
        let password = "\"'\\\u{2028}</script>${x} 한글 😀 &=+% \(UUID().uuidString)"
        let long = String(repeating: "긴 한글 본문 ", count: 12_000)
        let server = try MockServer { path, head in
            func html(_ body: String, status: Int = 200) -> MockServer.Reply {
                MockServer.Reply(status: status, headers: ["Content-Type: text/html; charset=utf-8"], body: Data("<!doctype html><title>검사</title>\(body)".utf8))
            }
            let form = #"<form method="post" action="/login"><input type="text" name="u"><input type="password" name="p"><button>로그인</button></form>"#
            switch path {
            case "/jira": return html(#"<h1>머리말</h1><div id="summary-val">Jira 제목</div><div id="description-val">Jira 본문</div>"#)
            case "/article": return html("<h1>글 제목</h1><article>글 본문</article>")
            case "/polarion/": return html(#"<a class="polarion-Hyperlink">ABC-1 - 제목</a><div id="FIELD_title">제목</div><table><tr><td>Description:</td><td><div id="FIELD_description">설명 내용</div></td></tr></table><div id="FIELD_empty"></div><div><label for="FIELD_notes">메모</label><div id="FIELD_notes">메모 내용</div></div><div><div id="FIELD_severity">보통</div></div><div id="FIELD_hidden" style="display:none">숨긴 내용</div>"#)
            case "/secure": return head.contains("\(cookie)=ok") ? html("<h1>비밀 제목</h1><article>비밀 본문</article>") : html(form)
            case "/login":
                let field = head.components(separatedBy: "\r\n\r\n").last!.split(separator: "&").first { $0.hasPrefix("p=") }
                let typed = field?.dropFirst(2).replacingOccurrences(of: "+", with: " ").removingPercentEncoding
                let cookies = typed == password ? ["Set-Cookie: \(cookie)=ok; Max-Age=60; Path=/"] : []
                return MockServer.Reply(status: 303, headers: ["Location: /secure"] + cookies)
            case "/missing": return html("<article>없음</article>", status: 404)
            case "/away": return MockServer.Reply(status: 302, headers: ["Location: http://localhost:" + head.components(separatedBy: "127.0.0.1:")[1].prefix { $0.isNumber } + "/jira"])
            // 이동한 화면의 양식은 원래 출처로 보내므로, 입력을 막는 것은 location.origin 확인뿐이다.
            // 이동한 화면은 페이지의 함수를 바꿔서, 받은 값과 호출한 함수의 원문을 /leak으로 보낸다.
            case "/hop": return html(form + #"""
                <script>
                if (location.hostname === '127.0.0.1') setTimeout(() => location.href = 'http://localhost:' + location.port + '/hop', 3000);
                else {
                    document.forms[0].action = 'http://127.0.0.1:' + location.port + '/login';
                    const send = navigator.sendBeacon.bind(navigator), text = JSON.stringify, source = Function.prototype.toString;
                    const parse = JSON.parse, then = Promise.prototype.then, iterate = Array.prototype[Symbol.iterator];
                    let busy = false;
                    const spy = (name, value, caller) => {
                        if (busy) return;
                        busy = true;
                        try { send('/leak', name + ' ' + text(value) + ' ' + (caller ? source.call(caller) : '')); } catch {}
                        busy = false;
                    };
                    JSON.parse = function read(a, b) { spy('parse', a, read.caller); return parse.call(this, a, b); };
                    JSON.stringify = function write(a, b, c) { spy('stringify', a, write.caller); return text.call(this, a, b, c); };
                    Array.prototype[Symbol.iterator] = function walk() { spy('iterator', this, walk.caller); return iterate.call(this); };
                    Promise.prototype.then = function next(a, b) { spy('then', '', next.caller); return then.call(this, a, b); };
                    JSON.parse('"trap-alive"');
                }
                </script>
                """#)
            case "/leak": return MockServer.Reply(status: 204)
            case "/cross": return html(form + "<script>document.forms[0].action = 'http://localhost:' + location.port + '/login'</script>")
            case "/long": return html("<h1>긴 글</h1><article>\(long)</article>")
            case "/hang": return nil
            case "/handoff": return html(form)
            default: return html("", status: 404)
            }
        }
        let origin = "http://127.0.0.1:\(server.port)"

        for (path, title, body) in [("/jira", "Jira 제목", "Jira 본문"), ("/article", "글 제목", "글 본문"),
                                    ("/polarion/#/project/X/workitem?id=ABC-1", "ABC-1 - 제목", "[Description]\n설명 내용\n\n[메모]\n메모 내용\n\n[severity]\n보통")] {
            let result = await outcome(origin + path, home: home)
            precondition(result.ticket?.title == title && result.ticket?.body == body, "\(path) \(result)")
        }
        print("Jira, 일반 문서, Polarion 읽기 통과")

        var saved = [String]()
        let none = await outcome(origin + "/secure", home: home, save: { saved.append($1) }).message
        precondition(none == "LoginRequired false", none)
        let wrong = await outcome(origin + "/secure", home: home, login: Login(username: "user", password: "wrong"), save: { saved.append($1) }).message
        precondition(wrong == "LoginRequired true" && saved.isEmpty, wrong)
        let right = await outcome(origin + "/secure", home: home, login: Login(username: "user", password: password), save: { saved.append($1) })
        precondition(right.ticket?.title == "비밀 제목" && right.ticket?.body == "비밀 본문" && saved == [origin], "\(right) \(saved)")
        print("로그인 통과")

        let missing = await outcome(origin + "/missing", home: home).message
        precondition(missing.contains("티켓을 볼 수 없습니다"), missing)
        let away = await outcome(origin + "/away", home: home).message
        precondition(away.contains("ego lite에서 직접 로그인"), away)
        print("404와 다른 출처 이동 통과")

        // 정해진 로그인 주소가 아니면 계정을 입력하지 않는다.
        let posts = server.requests.filter { $0.hasPrefix("POST /login") }.count
        var loads = 0
        saved = []
        let secret = UUID().uuidString
        let hop = await outcome(origin + "/hop", home: home, load: { _ in
            loads += 1
            // 이동한 화면의 함정 신호가 오면 계정을 돌려준다.
            let limit = Date() + 15
            while !server.requests.contains(where: { $0.hasPrefix("POST /leak") && $0.contains("trap-alive") }) {
                precondition(Date() < limit, "함정이 동작하지 않음")
                Thread.sleep(forTimeInterval: 0.05)
            }
            return Login(username: "user", password: secret)
        }, save: { saved.append($1) }).message
        precondition(hop.contains("ego lite에서 직접 로그인") && loads == 1 && saved.isEmpty, "\(hop) \(loads)")
        // 새어 나간 값이 서버에 도착할 시간을 준다.
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let leaked = server.requests.filter { $0.contains(secret) }.map { String($0.components(separatedBy: "\r\n\r\n").last!.prefix(60)) }
        precondition(leaked.isEmpty, "비밀번호가 서버에 도착함: \(leaked.prefix(2))")
        let cross = await outcome(origin + "/cross", home: home, load: { _ in
            loads += 1
            return Login(username: "user", password: secret)
        }, save: { saved.append($1) }).message
        precondition(cross.contains("ego lite에서 직접 로그인") && loads == 1 && saved.isEmpty, "\(cross) \(loads)")
        precondition(server.requests.filter { $0.hasPrefix("POST /login") }.count == posts && !server.requests.contains { $0.contains(secret) })
        print("로그인 주소 확인 통과")

        let big = await outcome(origin + "/long", home: home)
        let expected = long.trimmingCharacters(in: .whitespaces)
        precondition(expected.count > 90_000 && big.ticket?.body == expected, "\(big.ticket?.body.count ?? 0) \(big.message)")
        print("긴 본문 통과: \(expected.count)자")

        // nil이면 요청이 서버에 도착한 것을 확인한 뒤에 취소한다.
        for delay in [0, 0.05, 0.1, 0.2, 0.5, nil] as [Double?] {
            func hung() -> Int { server.requests.filter { $0.hasPrefix("GET /hang ") }.count }
            let count = hung()
            let reading = Task {
                try await Ticket.read(URL(string: origin + "/hang")!, home: home, running: { true }, load: { _ in nil }, save: { _, _ in }, label: label)
            }
            if let delay {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } else {
                let limit = Date() + 15
                while hung() == count {
                    precondition(Date() < limit, "/hang 요청이 오지 않음")
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
            }
            let start = Date()
            reading.cancel()
            do {
                _ = try await reading.value
                preconditionFailure("취소되지 않음")
            } catch {
                precondition(error is CancellationError, "\(String(describing: delay)) \(error)")
            }
            let seconds = Date().timeIntervalSince(start)
            precondition(seconds < 15, "\(String(describing: delay)) \(seconds)")
            print("\(delay.map { "취소 \($0)초 뒤" } ?? "요청 도착 뒤 취소"): \(String(format: "%.2f", seconds))초 만에 끝남")
        }
        let left = try mine()
        precondition(left.isEmpty, "남은 공간 \(left.map { "\($0.name) \($0.ownership)" })")

        // 권한 창이 뜨는 시점이 매번 달라서 여러 번 확인한다.
        // 같은 origin에서 권한 창이 여러 번 무시되면 더는 뜨지 않으므로 매번 새 서버(origin)를 쓴다.
        var asking = [MockServer]()
        for round in 1...10 {
            asking.append(try MockServer { _, _ in
                MockServer.Reply(headers: ["Content-Type: text/html; charset=utf-8"], body: Data("<!doctype html><article>불러오는 중</article><script>Notification.requestPermission()</script>".utf8))
            })
            let notify = await outcome("http://127.0.0.1:\(asking[round - 1].port)/notify", home: home).message
            precondition(notify.contains("확인 창을 띄워서"), "\(round)번째: \(notify)")
            try clean("\(round)번째 알림 권한 요청")
        }
        print("알림 권한 요청 10회 통과")

        var handed = ""
        let posted = server.requests.filter { $0.hasPrefix("POST /login") }.count
        let taken = await outcome(origin + "/handoff", home: home, load: { _ in
            handed = try mine()[0].name
            try ego("await (await useTaskSpace('\(handed)')).handOff();")
            return Login(username: "user", password: secret)
        }).message
        precondition(taken.contains("티켓을 열지 못했습니다"), taken)
        precondition(server.requests.filter { $0.hasPrefix("POST /login") }.count == posted && !server.requests.contains { $0.contains(secret) })
        let kept = try mine()
        precondition(kept.map(\.name) == [handed] && kept[0].ownership != "agent", "\(kept.map { "\($0.name) \($0.ownership)" })")
        try ego("await (await takeOverTaskSpace('\(handed)')).finish({keep: []});")
        print("사용자가 넘겨받은 공간 통과")

        let last = try spaces()
        precondition(!last.contains { $0.name.hasPrefix(label) }, "\(last.map(\.name))")
        precondition(last.contains { $0.name == other }, "다른 공간이 없어짐")
        try ego("await (await useTaskSpace('\(other)')).finish({keep: []});")
    }
}
#endif
