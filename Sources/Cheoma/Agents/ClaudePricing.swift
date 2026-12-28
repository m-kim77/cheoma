import Foundation

/// 비용을 셈할 토큰 양. 출력 · 캐시 쓰기는 입력가의 정해진 배수라 입력 토큰으로 환산해 합치고, 배수가 모델마다 다른 캐시 읽기만 따로 둔다
struct ClaudeTokens: Equatable, Sendable {
    var input = 0.0
    var cacheRead = 0.0

    static func + (a: ClaudeTokens, b: ClaudeTokens) -> ClaudeTokens {
        ClaudeTokens(input: a.input + b.input, cacheRead: a.cacheRead + b.cacheRead)
    }

    func cost(at rate: ClaudeRate) -> Double { input * rate.input + cacheRead * rate.cacheRead }
}

/// 모델 하나의 단가 (토큰 하나에 달러)
struct ClaudeRate: Equatable, Sendable {
    var input: Double
    var cacheRead: Double
}

/// 토큰 → API 가격.
/// 단가는 끝난 세션의 cost-state(Claude Code가 셈한 모델별 토큰과 비용)로 배운다. 새 모델이 나와도 앱을 고치지 않아도 된다.
/// 배운 적이 없는 모델은 공식 가격표를, 가격표에도 없는 버전은 같은 계열의 바로 앞 버전 단가를 쓴다
enum ClaudePricing {
    /// 출력은 입력가의 5배, 캐시 쓰기는 5분 1.25배 · 1시간 2배 (모든 모델). 빠른 모드는 전부 2배
    static func tokens(input: Int, output: Int, cacheRead: Int, cacheCreation: Int, cacheCreation5m: Int, isFast: Bool = false) -> ClaudeTokens {
        // 5분 · 1시간 구분이 없으면 1시간으로 본다 (Claude Code 기본값)
        let oneHour = max(0, cacheCreation - cacheCreation5m)
        let scale = isFast ? 2.0 : 1
        return ClaudeTokens(input: scale * (Double(input) + 5 * Double(output) + 1.25 * Double(cacheCreation5m) + 2 * Double(oneHour)),
                            cacheRead: scale * Double(cacheRead))
    }

    /// 웹 검색 한 번의 값. cost-state의 비용에는 들어 있지만 토큰 값이 아니라서 단가를 배울 때 뺀다
    static let webSearchCost = 0.01

    /// 공식 가격표 (platform.claude.com/docs/en/about-claude/pricing, 2026-12-23 확인): 계열마다 가격이 바뀐 버전만, 백만 토큰에 달러
    private static let listPrices: [(family: String, version: [Int], input: Double, cacheRead: Double)] = [
        ("fable", [5], 10, 1), ("fable", [5, 1], 10, 0.25), ("fable", [5, 2], 8, 0.2),
        ("mythos", [5], 10, 1), ("mythos", [5, 1], 10, 0.25), ("mythos", [5, 2], 8, 0.2),
        ("opus", [4], 15, 1.5), ("opus", [4, 5], 5, 0.5), ("opus", [5, 5], 4, 0.2),
        ("sonnet", [4, 5], 3, 0.3), ("sonnet", [5], 2, 0.2), ("sonnet", [5, 5], 2, 0.1),
        ("haiku", [4, 5], 1, 0.1), ("haiku", [5, 5], 0.1, 0.01),
    ]

    /// 이 모델의 단가. 모르는 계열이면 nil
    static func rate(for model: String, learned: [String: ClaudeRate]) -> ClaudeRate? {
        if let rate = learned[model] { return rate }
        guard let family = Set(listPrices.map(\.family)).first(where: model.contains) else { return nil }
        let listed = listPrices.filter { $0.family == family }
            .map { (version: $0.version, rate: ClaudeRate(input: $0.input / 1e6, cacheRead: $0.cacheRead / 1e6)) }
        let known = listed + learned.filter { $0.key.contains(family) }.map { (version: version(of: $0.key), rate: $0.value) }
        // 같은 버전이면 뒤에 붙인 배운 단가가 이긴다
        let sorted = known.enumerated().sorted { a, b in
            a.element.version == b.element.version ? a.offset < b.offset : a.element.version.lexicographicallyPrecedes(b.element.version)
        }.map(\.element)
        let wanted = version(of: model)
        return (sorted.last { !wanted.lexicographicallyPrecedes($0.version) } ?? sorted.first)?.rate
    }

    /// "claude-haiku-4-5-20251001" → [4, 5] (날짜는 뺀다)
    private static func version(of model: String) -> [Int] {
        model.split { !$0.isLetter && !$0.isNumber }.compactMap { Int($0) }.filter { $0 < 1_000 }
    }

    // MARK: - 배우기

    /// 캐시 읽기 값은 입력가의 이 배수 중 하나다 (지금까지 나온 모델 모두)
    private static let cacheReadRatios = [0.025, 0.05, 0.1]

    static func learnRates(from samples: [AgentUsageReader.CostStateSample]) -> [String: ClaudeRate] {
        var sessions: [String: [AgentUsageReader.CostStateSample.Model]] = [:]
        for sample in samples where !sample.hasUnknownModelCost {
            for (model, usage) in sample.models where usage.hasCacheSplit && usage.tokens.input >= 1_000 && usage.cost > 0 {
                sessions[model, default: []].append(usage)
            }
        }
        return sessions.reduce(into: [:]) { rates, item in rates[item.key] = learn(from: item.value, model: item.key) }
    }

    /// 배수마다 세션별 입력 단가를 내 보고, 세션끼리 가장 고르게 맞는 것을 고른다. 가릴 수 없으면(세션 하나 …) 가격표의 배수.
    /// 단가는 중앙값이라 빠른 모드가 섞인 세션 같은 예외에 흔들리지 않는다
    private static func learn(from sessions: [AgentUsageReader.CostStateSample.Model], model: String) -> ClaudeRate {
        let usual = rate(for: model, learned: [:]).map { $0.cacheRead / $0.input } ?? 0.1
        let fits = ([usual] + cacheReadRatios).map { ratio in
            let rates = sessions.map { $0.cost / ($0.tokens.input + ratio * $0.tokens.cacheRead) }
            let input = median(rates)
            return (ratio: ratio, input: input, spread: median(rates.map { abs($0 / input - 1) }))
        }
        // 차이가 이보다 작으면 셈의 오차로 보고 앞의 것(가격표의 배수)을 쓴다
        let best = fits.dropFirst().reduce(fits[0]) { $1.spread < $0.spread - 1e-6 ? $1 : $0 }
        return ClaudeRate(input: best.input, cacheRead: best.ratio * best.input)
    }

    private static func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
}
