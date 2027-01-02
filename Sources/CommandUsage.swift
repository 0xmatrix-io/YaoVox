// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit

/// One receipt per HTTP response. A rejected intent can still cost tokens.
/// Persist only counters, separated by service and configured model.
struct CommandUsage:Codable {
    struct Receipt {
        let input,output,cached,total:Int?
        let fee:Decimal?
        let currency:String?
        init(_ bytes:Data) {
            struct Usage:Decodable {
                struct Details:Decodable {let cached_tokens:Int?}
                let prompt_tokens,completion_tokens,input_tokens,output_tokens,total_tokens:Int?
                let prompt_cache_hit_tokens,prompt_cache_miss_tokens:Int?
                let prompt_tokens_details,input_tokens_details:Details?
            }
            struct Envelope:Decodable { let usage:Usage? }
            struct Charge:Decodable {
                struct Cost:Decodable {let cost:Decimal?;let currency:String?}
                let usage:Cost?
            }
            let decoder = JSONDecoder()
            let usage = (try? decoder.decode(Envelope.self,from:bytes))?.usage
            func count(_ n:Int?) -> Int? {
                guard let n,(0...1_000_000_000).contains(n) else {return nil}
                return n
            }
            let i = count(usage?.input_tokens ?? usage?.prompt_tokens)
            let o = count(usage?.output_tokens ?? usage?.completion_tokens)
            let sum = count(usage?.total_tokens)
            input = i
            output = o
            if let sum {total = sum}
            else if let i,let o {total = i+o}
            else {total = nil}
            var hit = count(usage?.input_tokens_details?.cached_tokens ?? usage?.prompt_tokens_details?.cached_tokens ?? usage?.prompt_cache_hit_tokens)
            if hit == nil,let i,let miss = count(usage?.prompt_cache_miss_tokens),miss <= i {hit = i-miss}
            cached = if let hit,let i,hit <= i {hit} else {nil}
            let charge = (try? decoder.decode(Charge.self,from:bytes))?.usage
            if let value = charge?.cost, value >= 0, value <= 1_000_000,
               let unit = charge?.currency?.uppercased(), ["CNY","USD"].contains(unit) {
                fee = value
                currency = unit
            } else {
                fee = nil
                currency = nil
            }
        }
    }

    struct Totals:Codable {
        var calls = 0, missing = 0, incomplete = 0
        var input = 0, output = 0, total = 0, cached = 0, unknownCache = 0
        var fees:[String:Decimal] = [:]
        var priced = 0

        mutating func add(_ receipt:Receipt) {
            calls += 1
            if let fee = receipt.fee,let unit = receipt.currency {
                fees[unit,default:0] += fee
                priced += 1
            }
            guard let sum = receipt.total else {missing += 1;return}
            total += sum
            guard let i = receipt.input,let o = receipt.output,i+o == sum else {incomplete += 1;return}
            input += i
            output += o
            if let hit = receipt.cached {cached += hit}
            else {unknownCache += i}
        }

        // Public Flash rates in CNY per million tokens, off-peak to peak.
        // Missing cache detail widens the interval. Never infer a wallet balance.
        // https://api-docs.deepseek.com/zh-cn/quick_start/pricing/
        static func canEstimate(_ model:String) -> Bool {
            guard let id = model.split(separator:"/").last?.lowercased() else {return false}
            return ["deepseek-flash","deepseek-v4-flash","deepseek-v4.1-flash"].contains(id)
        }
        func estimate(_ model:String) -> ClosedRange<Decimal>? {
            guard Self.canEstimate(model),calls > missing+incomplete else {return nil}
            let low = (Decimal(input-cached-unknownCache) + Decimal(cached+unknownCache)/50 + Decimal(output)*4)/1_000_000
            let high = (Decimal(input-cached)*2 + Decimal(cached)/25 + Decimal(output)*8)/1_000_000
            return low...high
        }
    }

    private(set) var all = Totals(), today = Totals(), month = Totals()
    private(set) var since:Date?
    private var last:Date?

    func period(at now:Date) -> Self {
        var result = self
        let calendar = Calendar.current
        if let last {
            if !calendar.isDate(last,inSameDayAs:now) { result.today = Totals() }
            if !calendar.isDate(last,equalTo:now,toGranularity:.month) { result.month = Totals() }
        }
        return result
    }
    mutating func add(_ receipt:Receipt,at now:Date) {
        self = period(at:now)
        since = since ?? now
        last = now
        all.add(receipt)
        today.add(receipt)
        month.add(receipt)
    }

    static func key(_ service:CommandService) -> String {
        let id = service.address.trimmingCharacters(in:CharacterSet(charactersIn:"/")) + "\n" + service.model
        return "command-usage-v1." + Data(SHA256.hash(data:Data(id.utf8))).base64EncodedString()
    }
    @MainActor static func record(_ receipt:Receipt,for service:CommandService,defaults:UserDefaults = .standard) {
        let id = key(service)
        var usage = CommandUsage()
        if let data = defaults.data(forKey:id) {
            guard let saved = try? JSONDecoder().decode(Self.self,from:data) else {return}
            usage = saved
        }
        usage.add(receipt,at:Date())
        if let data = try? JSONEncoder().encode(usage) {defaults.set(data,forKey:id)}
    }
}
