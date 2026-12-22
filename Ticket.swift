import Foundation

struct Ticket: Decodable, Sendable {
    let title: String
    let body: String

    struct LoginRequired: Error {
        let origin: String
        let rejected: Bool
    }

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
        let files = FileManager.default
            try Data().write(to: outputURL)
            let file = try FileHandle(forWritingTo: outputURL)
            defer { try? file.close(); try? files.removeItem(at: outputURL) }
            task.standardOutput = file
            try task.run()
                }
            }
        }
        try Task.checkCancellation()
        var submitted = false
        let attempts = polarion ? 20 : 6
        var previous: Data?
        for attempt in 0..<attempts {
            try Task.checkCancellation()
            switch String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) {
            case "manual": throw manual
            case "login":
                guard scheme == "https" || host == "127.0.0.1" else { throw manual }
                guard !submitted else { throw LoginRequired(origin:origin, rejected:true) }
                    throw LoginRequired(origin:origin, rejected:false)
                }
                try Task.checkCancellation()
                guard String(decoding:result,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines) == "submitted" else { throw manual }
                submitted = true
                try await Task.sleep(nanoseconds: 900_000_000)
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
                    return ticket
                }
                throw failure("티켓을 읽지 못했습니다. 본문을 복사해 붙여 넣어 주세요.")
            }
            if attempt + 1 < attempts { try await Task.sleep(nanoseconds: 650_000_000) }
        }
        if polarion { throw failure("Polarion에서 티켓 번호와 본문을 확인하지 못했습니다. 개별 작업 항목의 주소를 입력해 주세요.") }
        throw failure("티켓 본문을 찾지 못했습니다. 잠시 후 다시 시도하거나 직접 붙여 넣어 주세요.")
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