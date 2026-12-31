import Foundation

/// Always protected, even when Privacy Shield is off. Only the destination host counts;
/// a search, article or message mentioning a bank is not a visit to that bank.
enum SensitiveSites {
    static let refusal = "Mindsurf doesn't work on banking, payment, exchange or password manager sites."

    // Benson's built-in sensitiveSites (Resources/Shared/privacy-apps.json).
    private static let hosts: Set<Substring> = [
        "1password.com", "1password.ca", "1password.eu", "bitwarden.com", "bitwarden.eu", "lastpass.com",
        "dashlane.com", "keepersecurity.com", "keepersecurity.eu", "nordpass.com", "pass.proton.me",
        "roboform.com", "passwords.google.com", "vault.zoho.com",
        "chase.com", "bankofamerica.com", "wellsfargo.com", "citi.com", "citibank.com", "capitalone.com",
        "usbank.com", "pnc.com", "schwab.com", "fidelity.com", "vanguard.com", "americanexpress.com",
        "discover.com", "ally.com", "sofi.com", "chime.com", "usaa.com", "navyfederal.org", "truist.com",
        "tdbank.com", "citizensbank.com", "regions.com", "key.com", "53.com", "huntington.com", "synchrony.com",
        "mysynchrony.com", "marcus.com", "etrade.com", "robinhood.com", "merrilledge.com", "ml.com",
        "betterment.com", "wealthfront.com", "paypal.com", "venmo.com", "cash.app", "wise.com", "revolut.com",
        "monzo.com", "barclays.co.uk", "hsbc.com", "hsbc.co.uk", "lloydsbank.com", "lloydsbank.co.uk",
        "natwest.com", "santander.co.uk", "nationwide.co.uk", "halifax.co.uk", "halifax-online.co.uk",
        "tsb.co.uk", "starlingbank.com", "firstdirect.com", "virginmoney.com", "rbs.co.uk", "bankofscotland.co.uk",
        "n26.com", "bunq.com", "deutsche-bank.de", "commerzbank.de", "sparkasse.de", "ing.nl", "ing.de",
        "abnamro.nl", "rabobank.nl", "rbcroyalbank.com", "td.com", "scotiabank.com", "bmo.com", "cibc.com",
        "tangerine.ca", "desjardins.com", "commbank.com.au", "westpac.com.au", "anz.com", "anz.com.au",
        "nab.com.au", "onlinesbi.sbi", "hdfcbank.com", "icicibank.com", "axisbank.com", "mufg.jp", "smbc.co.jp",
        "mizuhobank.co.jp", "jp-bank.japanpost.jp", "emiratesnbd.com", "alrajhibank.com.sa",
        "bb.com.br", "caixa.gov.br", "itau.com.br", "bradesco.com.br", "banco.bradesco", "santander.com.br",
        "nubank.com.br", "inter.co", "bancointer.com.br", "c6bank.com.br", "picpay.com", "mercadopago.com.br",
        "coinbase.com", "kraken.com", "binance.com", "gemini.com", "crypto.com"
    ]

    static func isProtected(_ raw: String) -> Bool {
        let address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return false }
        let lower = address.prefix(8).lowercased()
        let explicit = lower.hasPrefix("https://") || lower.hasPrefix("http://")
        let absolute = explicit ? address : "https://" + address
        // A bare email address typed into a browser is not a destination.
        guard let url = URL(string: absolute), explicit || url.user == nil else { return false }
        return isProtected(url)
    }

    static func isProtected(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host else { return false }
        return isProtectedHost(host)
    }

    static func isProtectedHost(_ host: String) -> Bool {
        var suffix = host.lowercased()[...]
        while suffix.last == "." { suffix = suffix.dropLast() }
        // Compare whole DNS labels, not arbitrary suffixes like "notchase.com".
        while let dot = suffix.firstIndex(of: ".") {
            if hosts.contains(suffix) { return true }
            suffix = suffix[suffix.index(after: dot)...]
        }
        return false
    }
}
