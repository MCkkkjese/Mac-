// SmartZhuyin：中英自動判斷器
//
// 原理：在注音鍵盤上，一個音節必定依「聲母 → 介音 → 韻母 → 聲調」的順序輸入，
// 且組出來的注音必須是國語裡真的存在的音節。英文單字幾乎一定違反這個規則
// （例如 hello = ㄘㄍ… 兩個聲母），所以只要「目前未完成的這串鍵」排不成合法
// 注音開頭，就判定為英文。
//
// 這個檔案只放純邏輯，不碰 UI，方便單獨測試（見 SmartDetectorTest.cpp）。

#pragma once

#include <algorithm>
#include <cctype>
#include <fstream>
#include <functional>
#include <mutex>
#include <string>
#include <unordered_set>

#include "Mandarin.h"
#include "SmartSyllablePrefixes.h"

namespace SmartZhuyin {

using Formosa::Mandarin::BopomofoKeyboardLayout;
using Formosa::Mandarin::BopomofoSyllable;

// 整串都是小寫英文字母（且非空）
inline bool IsLowerLetterRun(const std::string& s) {
  if (s.empty()) return false;
  for (char c : s) {
    if (c < 'a' || c > 'z') return false;
  }
  return true;
}

inline const std::unordered_set<std::string>& SyllablePrefixSet() {
  static const std::unordered_set<std::string> set = [] {
    std::unordered_set<std::string> s;
    for (const char* p : kSmartSyllablePrefixes) s.insert(p);
    return s;
  }();
  return set;
}

// 這串鍵（依輸入順序、不含聲調）能不能是某個合法注音音節的開頭？
// 遇到一個鍵對應多個注音（倚天26、許氏等配置）就無法判斷，一律回傳 true（當中文）。
inline bool IsValidSyllablePrefix(const BopomofoKeyboardLayout* layout,
                                  const std::string& keys) {
  if (!layout) return true;
  int lastSlot = 0;
  std::string composed;
  for (char k : keys) {
    auto comps = layout->keyToComponents(k);
    if (comps.size() != 1) return true;
    BopomofoSyllable syl(comps[0]);
    int slot = syl.hasConsonant()     ? 1
               : syl.hasMiddleVowel() ? 2
               : syl.hasVowel()       ? 3
                                      : 4;
    if (slot == 4) return true;          // 聲調鍵：交給原本流程
    if (slot <= lastSlot) return false;  // 順序錯了，或同一類出現兩次
    lastSlot = slot;
    composed += syl.composedString();
  }
  return composed.empty() || SyllablePrefixSet().count(composed) > 0;
}

// 以下兩張表是用 /usr/share/dict/words 掃出「全是字母、又剛好是合法一聲注音」
// 的英文字後人工挑選的（掃描結果只有 37 個，大多是單一字母）。
//
// 對應的注音極罕用 → 一律當英文：a=ㄇ、do=ㄎㄟ、no=ㄙㄟ
inline bool IsAlwaysEnglishWord(const std::string& s) {
  static const std::unordered_set<std::string> words = {"a", "do", "no"};
  return words.count(s) > 0;
}

// 對應的注音很常用（up=ㄧㄣ 因/音）→ 只有在上一段是英文時才當英文
inline bool IsAmbiguousEnglishWord(const std::string& s) {
  static const std::unordered_set<std::string> words = {"up"};
  return words.count(s) > 0;
}

enum class Verdict { kChinese, kEnglish };

inline bool IsToneKey(const BopomofoKeyboardLayout* layout, char key) {
  if (!layout) return false;
  auto comps = layout->keyToComponents(key);
  return comps.size() == 1 && BopomofoSyllable(comps[0]).hasToneMarker() &&
         !BopomofoSyllable(comps[0]).hasConsonant() &&
         !BopomofoSyllable(comps[0]).hasMiddleVowel() &&
         !BopomofoSyllable(comps[0]).hasVowel();
}

// 按下一個鍵時：目前未完成的鍵 + 這個鍵，是否該轉成英文？
// - 整串都是字母、排不成注音 → 英文（hello、the）
// - 前面是字母、這個鍵是符號（, . / ; 等）而排不成注音 → 英文（go, ok.）
//   合法的中文一定排得成注音，所以只有「本來就會變亂碼」的情況才會轉英文
inline Verdict JudgeOnKey(const BopomofoKeyboardLayout* layout,
                          const std::string& run, char key) {
  std::string trial = run + key;
  bool letters = IsLowerLetterRun(trial);
  bool lettersThenSymbol = IsLowerLetterRun(run) && !IsToneKey(layout, key) &&
                           !(key >= 'a' && key <= 'z');
  if (!letters && !lettersThenSymbol) return Verdict::kChinese;
  return IsValidSyllablePrefix(layout, trial) ? Verdict::kChinese
                                              : Verdict::kEnglish;
}

// 英文字典：macOS 內建單字表 + 常見科技字 + 使用者打過的英文字（會記住）
class EnglishLexicon {
 public:
  static EnglishLexicon& Shared() {
    static EnglishLexicon lex;
    return lex;
  }
  void LoadIfNeeded(const std::string& learnedPath) {
    std::lock_guard<std::mutex> g(mu_);
    if (loaded_) return;
    loaded_ = true;
    learnedPath_ = learnedPath;
    LoadFile("/usr/share/dict/words");
    if (!learnedPath.empty()) LoadFile(learnedPath);
    for (const char* w : {"iphone", "ipad", "mac", "macbook", "email", "gmail", "google", "youtube",
                          "facebook", "line", "wifi", "app", "apps", "ok", "okay", "online", "offline",
                          "github", "chatgpt", "claude", "ai", "pdf", "excel", "word", "ppt", "zoom",
                          "instagram", "ig", "fb", "lol", "btw", "imo", "vs", "app", "windows", "android",
                          "netflix", "spotify", "switch", "ps", "xbox", "nba", "mlb", "cpbl", "ios", "macos"}) {
      words_.insert(w);
    }
  }
  bool Contains(const std::string& w) const {
    std::lock_guard<std::mutex> g(mu_);
    return words_.count(Lower(w)) > 0;
  }
  // 使用者打出的英文字記起來，下次切分時優先保留
  void Learn(const std::string& word) {
    std::string w = Lower(word);
    if (w.size() < 2 || !IsLowerLetterRun(w)) return;
    std::lock_guard<std::mutex> g(mu_);
    if (!words_.insert(w).second) return;
    if (learnedPath_.empty()) return;
    std::ofstream f(learnedPath_, std::ios::app);
    if (f) f << w << "\n";
  }

 private:
  static std::string Lower(std::string s) {
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return std::tolower(c); });
    return s;
  }
  void LoadFile(const std::string& path) {
    std::ifstream f(path);
    std::string line;
    while (std::getline(f, line)) {
      if (!line.empty() && line[0] != '#') words_.insert(Lower(line));
    }
  }
  mutable std::mutex mu_;
  bool loaded_ = false;
  std::string learnedPath_;
  std::unordered_set<std::string> words_;
};

// 英文模式中按了聲調鍵（3 4 6 7）：使用者可能打完英文直接接注音（例如 iphoneji3 → iphone + 我）。
// 從英文尾巴試著切出 1～4 個鍵當注音，回傳要切出的長度；0 表示不切（維持英文，例如 mp3）。
//   readingScore(keys) 回傳「keys + 聲調」在詞庫裡最高的分數（log 機率）；讀音不存在回傳 -1e9
//   isEnglish(prefix) 回傳切剩的前段是不是已知英文字
inline size_t ChooseZhuyinSuffix(const BopomofoKeyboardLayout* layout, const std::string& english,
                                 const std::function<double(const std::string&)>& readingScore,
                                 const std::function<bool(const std::string&)>& isEnglish) {
  size_t best = 0;
  double bestScore = -1e9;
  for (size_t k = 1; k <= 4 && k + 2 <= english.size(); ++k) {
    std::string suffix = english.substr(english.size() - k);
    std::string prefix = english.substr(0, english.size() - k);
    if (!IsLowerLetterRun(suffix) || !IsValidSyllablePrefix(layout, suffix)) continue;
    double score = readingScore(suffix);
    // 讀音不存在或極罕用（例如 ㄙ˙、ㄣˇ）→ 多半是英文本身（win7、top3），不切
    if (score < -5.5) continue;
    // 前段是 3 個字母以上的英文單字，強烈支持這個切法（2 個字母的字典字太雜，不加分）
    if (prefix.size() >= 3 && isEnglish(prefix)) score += 4.0;
    if (score > bestScore) {
      bestScore = score;
      best = k;
    }
  }
  return best;
}

// 按下空白鍵時：run 是未完成的鍵，readingExists 表示一聲讀音是否在詞庫裡。
inline Verdict JudgeOnSpace(const std::string& run, bool readingExists,
                            bool lastSegmentWasEnglish) {
  if (!IsLowerLetterRun(run)) return Verdict::kChinese;
  if (!readingExists) return Verdict::kEnglish;
  if (IsAlwaysEnglishWord(run)) return Verdict::kEnglish;
  if (lastSegmentWasEnglish && IsAmbiguousEnglishWord(run)) {
    return Verdict::kEnglish;
  }
  return Verdict::kChinese;
}

}  // namespace SmartZhuyin
