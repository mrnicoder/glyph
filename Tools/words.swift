// Спрашивает у проверки орфографии, встроенной в macOS. Ничего не скачивает, в сеть не выходит.
//
//   words complete <ru|en> < начала.txt   → начало <tab> слово слово … — частые слова с этим началом, до 20
//   words check    <ru|en> < слова.txt    → только те слова, которые система считает верными
//
// Под нагрузкой служба может не успеть ответить, и пустой ответ выглядит как «таких слов нет».
// Поэтому каждый блок закрывается контрольным вопросом с известным ответом: не сошлось — блок повторяется.
import AppKit

let mode = CommandLine.arguments[1], lang = CommandLine.arguments[2]
let input = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").map(String.init)
let checker = NSSpellChecker.shared

func complete(_ p: String) -> [String] {
    checker.completions(forPartialWordRange: NSRange(location: 0, length: (p as NSString).length), in: p, language: lang, inSpellDocumentWithTag: 0) ?? []
}
func correct(_ w: String) -> Bool {
    // Слова проверяются по одному: пачками система пропускает около 10 % случайных буквосочетаний.
    checker.checkSpelling(of: w, startingAt: 0, language: lang, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
}
/// Имена и названия словарь знает только с заглавной буквы: «Москва», «Monday».
func known(_ w: String) -> Bool { correct(w) || (w.count >= 4 && correct(w.prefix(1).uppercased() + w.dropFirst())) }

let trap = lang == "ru" ? "ыъфщжгх" : "xqzvkjw", sure = lang == "ru" ? "при" : "pre"
let expected = complete(sure).count
var out = "", retries = 0, failed = 0, i = 0
let size = 40
while i < input.count {
    let block = input[i..<min(i + size, input.count)]
    var lines: [String] = [], attempt = 0, verified = false
    while !verified && attempt < 12 {
        if mode == "check" {
            lines = block.filter(known)
            verified = !known(trap)
        } else {
            lines = block.map { p in
                var c = complete(p)
                if c.isEmpty { c = complete(p) }
                return p + "\t" + c.joined(separator: " ")
            }
            verified = complete(sure).count >= max(10, expected)
        }
        if !verified { attempt += 1; retries += 1; usleep(useconds_t(40_000 * attempt)) }
    }
    if verified { for l in lines { out += l + "\n" } } else { failed += block.count }
    i += size
}
FileHandle.standardOutput.write(out.data(using: .utf8)!)
if retries > 0 { FileHandle.standardError.write("\(mode) \(lang): повторов \(retries), без ответа \(failed)\n".data(using: .utf8)!) }
