// 單獨測試判斷器：模擬一連串按鍵，輸出每一段被判成中文 [中] 還是英文 [EN]。
// 編譯：見 Smart/run_tests.sh
#include <cstdio>
#include <string>
#include <vector>

#include "SmartDetector.h"

using namespace SmartZhuyin;
using Formosa::Mandarin::BopomofoKeyboardLayout;

static const BopomofoKeyboardLayout* L = BopomofoKeyboardLayout::StandardLayout();

static bool IsTone(char c) { return c == '3' || c == '4' || c == '6' || c == '7'; }

// 一聲讀音是否存在：從 data.txt 讀出所有一聲音節（輸入法裡是查詞庫 hasUnigrams）
#include <fstream>
#include <sstream>
#include <unordered_set>
static std::unordered_set<std::string> gTone1;
static void LoadTone1(const char* path) {
  std::ifstream f(path); std::string line;
  while (std::getline(f, line)) {
    std::istringstream ss(line); std::string reading; ss >> reading;
    if (reading.empty() || reading[0] == '_') continue;
    std::stringstream rs(reading); std::string syl;
    while (std::getline(rs, syl, '-')) {
      if (syl.find("ˊ") == std::string::npos && syl.find("ˇ") == std::string::npos &&
          syl.find("ˋ") == std::string::npos && syl.find("˙") == std::string::npos) gTone1.insert(syl);
    }
  }
}
static bool Tone1Exists(const std::string& run) {
  std::string composed;
  for (char k : run) composed += BopomofoSyllable(L->keyToComponents(k)[0]).composedString();
  return gTone1.count(composed) > 0;
}

// 回傳例如 "[中]su3cl3 [EN]hello "
static std::string Simulate(const std::string& keys) {
  std::string out, run, english, chinese;
  bool lastEnglish = false;
  auto flushChinese = [&] { if (!chinese.empty()) { out += "[中]" + chinese + " "; chinese.clear(); } };
  auto flushEnglish = [&] { if (!english.empty()) { out += "[EN]" + english + " "; english.clear(); lastEnglish = true; } };
  for (char c : keys) {
    if (!english.empty()) {               // 英文模式：空白結束這個字
      if (c == ' ') flushEnglish(); else english += c;
      continue;
    }
    if (c == ' ') {
      if (!run.empty() && JudgeOnSpace(run, Tone1Exists(run), lastEnglish) == Verdict::kEnglish) {
        flushChinese(); english = run; run.clear(); flushEnglish();
      } else { chinese += run + "_"; run.clear(); lastEnglish = false; }
      continue;
    }
    if (!IsTone(c) && JudgeOnKey(L, run, c) == Verdict::kEnglish) {
      flushChinese(); english = run + c; run.clear();
      continue;
    }
    if (IsTone(c)) { chinese += run + c; run.clear(); lastEnglish = false; continue; }
    run += c;
  }
  chinese += run; flushChinese(); flushEnglish();
  return out;
}

int main(int argc, char** argv) {
  LoadTone1(argc > 1 ? argv[1] : "../Data/data.txt");
  struct Case { const char* keys; const char* expect; const char* note; };
  std::vector<Case> cases = {
      {"su3cl3", "[中]su3cl3 ", "你好"},
      {"hello ", "[EN]hello ", "hello"},
      {"the ", "[EN]the ", "the"},
      {"ji3m/4", "[中]ji3m/4 ", "我用"},
      {"ji3m/4iphone ", "[中]ji3m/4 [EN]iphone ", "我用 iphone"},
      {"go ", "[EN]go ", "go（ㄕㄟ沒有一聲）"},
      {"u ", "[中]u_ ", "一"},
      {"up ", "[中]up_ ", "因（前面不是英文）"},
      {"get up ", "[EN]get [EN]up ", "get up（前面是英文 → up 也當英文）"},
      {"a ", "[EN]a ", "a"},
      {"do it ", "[EN]do [EN]it ", "do it"},
      {"rup ", "[中]rup_ ", "今（一聲）"},
      {"w8 ", "[中]w8_ ", "他"},
      {"vu3cj0 ", "[中]vu3cj0_ ", "喜歡"},
      {"vu3hu/", "[中]vu3 [EN]hu/ ", "打錯字 ㄘㄧ → 會變英文（可用倒退鍵救回）"},
      {"meeting ", "[EN]meeting ", "meeting"},
      {"vu.6fu3 ", "[中]vu.6fu3_ ", "學起"},
      {"ok ", "[EN]ok ", "ok"},
      {"yes ", "[EN]yes ", "yes"},
      {"zoom ", "[EN]zoom ", "zoom"},
      {"ru84ru84 ", "[中]ru84ru84_ ", "架架"},
      {"go, ", "[EN]go, ", "go,（英文接標點）"},
      {"5j/ ", "[中]5j/_ ", "中（含符號鍵的注音不受影響）"},
      {"su,4", "[中]su,4 ", "ㄋㄧㄝˋ（字母接符號但排得成注音）"},
  };
  int fail = 0;
  for (auto& c : cases) {
    std::string got = Simulate(c.keys);
    bool ok = got == c.expect;
    if (!ok) fail++;
    std::printf("%s %-16s %-28s %s\n", ok ? "✅" : "❌", c.keys, got.c_str(), c.note);
    if (!ok) std::printf("     預期: %s\n", c.expect);
  }
  // 英文尾巴切注音：分數取自詞庫實際數值
  auto score = [](const std::string& k) -> double {
    if (k == "ji") return -2.47; if (k == "eji") return -3.21; if (k == "su") return -2.97;
    if (k == "u") return -2.61; if (k == "p") return -7.9; if (k == "n") return -6.8; return -1e9;
  };
  auto isEn = [](const std::string& w) { return w == "iphone" || w == "hello" || w == "wi"; };
  struct SplitCase { const char* english; size_t expect; const char* note; };
  std::vector<SplitCase> splits = {
      {"iphoneji", 2, "iphone + 我"}, {"hellosu", 2, "hello + 你"},
      {"mp", 0, "mp3 維持英文"}, {"top", 0, "top3 維持英文"}, {"win", 0, "win7 維持英文"},
  };
  for (auto& c : splits) {
    size_t got = ChooseZhuyinSuffix(L, c.english, score, isEn);
    bool ok = got == c.expect;
    if (!ok) fail++;
    std::printf("%s 切分 %-10s → %zu  %s\n", ok ? "✅" : "❌", c.english, got, c.note);
  }
  std::printf("\n%zu 項，失敗 %d 項\n", cases.size() + splits.size(), fail);
  return fail ? 1 : 0;
}
