import 'dart:convert';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/child_profile.dart';
import '../models/question.dart';

class CurriculumService {
  static const _cacheKey = 'lockwill_remote_questions_cache_v1';
  static const _masteryKey = 'lockwill_question_mastery_v1';
  List<Question>? _cachedQuestions;
  final Set<String> _askedPromptsInSession = <String>{};
  final Random _random = Random();

  /// Chuẩn hóa ID câu hỏi để lưu lịch sử thông thạo (câu động gom theo dạng bài `dyn_vc`, `dyn_dd`...).
  String _masteryKeyForId(String id) {
    if (id.startsWith('dyn_')) {
      final parts = id.split('_');
      if (parts.length >= 2) return '${parts[0]}_${parts[1]}';
    }
    return id;
  }

  Future<Map<String, Map<String, int>>> _loadMasteryMap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_masteryKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map(
        (k, v) => MapEntry(
          k,
          Map<String, int>.from(
            (v as Map).map((sk, sv) => MapEntry(sk.toString(), (sv as num).toInt())),
          ),
        ),
      );
    } catch (_) {
      return {};
    }
  }

  /// Cập nhật kết quả đúng/sai từng câu: câu hay trả lời đúng sẽ giảm tần suất ra lại,
  /// câu bé từng làm sai được tăng ưu tiên xuất hiện lại để củng cố.
  Future<void> recordQuestionOutcomes(Map<String, bool> outcomes) async {
    if (outcomes.isEmpty) return;
    try {
      final mastery = await _loadMasteryMap();
      outcomes.forEach((id, firstTryCorrect) {
        final key = _masteryKeyForId(id);
        final current = mastery.putIfAbsent(
          key,
          () => {'correctStreak': 0, 'wrongCount': 0},
        );
        final streak = current['correctStreak'] ?? 0;
        final wrong = current['wrongCount'] ?? 0;
        if (firstTryCorrect) {
          current['correctStreak'] = streak + 1;
          current['wrongCount'] = max(0, wrong - 1);
        } else {
          current['correctStreak'] = 0;
          current['wrongCount'] = wrong + 1;
        }
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_masteryKey, jsonEncode(mastery));
    } catch (_) {}
  }

  /// Tự động tải ngân hàng câu hỏi mới nhất từ GitHub (không cần cài lại APK).
  Future<int> syncQuestionsFromGitHub(String repo) async {
    try {
      final cleanRepo = repo.trim().isEmpty ? 'newsboy01/LockWill' : repo.trim();
      final uri = Uri.parse(
        'https://raw.githubusercontent.com/$cleanRepo/main/assets/data/sample_questions.json',
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as List<dynamic>;
        final parsed = decoded
            .map((e) => Question.fromJson(e as Map<String, dynamic>))
            .toList();
        if (parsed.isNotEmpty) {
          _cachedQuestions = parsed;
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_cacheKey, res.body);
          return parsed.length;
        }
      }
    } catch (_) {
      // Mất mạng thì giữ nguyên cache hoặc bộ câu hỏi đóng sẵn trong app.
    }
    return 0;
  }

  /// Ước lượng tuần học thực tế theo năm học Việt Nam (khai giảng đầu tháng 9).
  static int estimateCurrentSchoolWeek([DateTime? now]) {
    final dt = now ?? DateTime.now();
    final schoolYearStartYear = dt.month >= 9 ? dt.year : dt.year - 1;
    final start = DateTime(schoolYearStartYear, 9, 5);
    final diffDays = dt.difference(start).inDays;
    if (diffDays <= 0) return 1;
    final week = (diffDays ~/ 7) + 1;
    return week.clamp(1, 35);
  }

  void resetSessionHistory() {
    _askedPromptsInSession.clear();
  }

  bool _matchesSubjectMode(Question q, String mode) {
    if (mode == 'random' || mode.isEmpty) return true;
    final sub = q.subject.toLowerCase();
    final target = mode.toLowerCase();
    if (target == 'tự nhiên & xã hội') {
      return sub.contains('tự nhiên') ||
          sub.contains('khoa học') ||
          sub.contains('đạo đức') ||
          sub.contains('lịch sử');
    }
    return sub.contains(target);
  }

  Future<List<Question>> loadQuestionsForChallenge({
    required ChildProfile profile,
    required QuestionDifficulty targetDifficulty,
    required int count,
  }) async {
    _cachedQuestions ??= await _loadFromAssets();
    final all = _cachedQuestions!;
    final mode = profile.subjectMode;
    final mastery = await _loadMasteryMap();

    // Lọc câu tĩnh cùng lớp + đúng chủ đề phụ huynh chọn.
    final sameGradeAndTopic = all
        .where((q) =>
            q.grade == profile.grade && _matchesSubjectMode(q, mode))
        .toList();

    // Phân 3 nhóm ưu tiên:
    // 1. Câu bé từng làm sai (wrongCount > 0) -> ưu tiên ra lại để củng cố
    // 2. Câu mới hoặc chưa thành thạo (correctStreak < 2)
    // 3. Câu bé đã trả lời đúng nhiều lần (correctStreak >= 2) -> ít ra lại hơn
    List<Question> prioritizeByMastery(List<Question> items) {
      final needReview = <Question>[];
      final learning = <Question>[];
      final mastered = <Question>[];
      for (final q in items) {
        final stats = mastery[_masteryKeyForId(q.id)];
        final wrong = stats?['wrongCount'] ?? 0;
        final streak = stats?['correctStreak'] ?? 0;
        if (wrong > 0) {
          needReview.add(q);
        } else if (streak >= 2) {
          mastered.add(q);
        } else {
          learning.add(q);
        }
      }
      needReview.shuffle(_random);
      learning.shuffle(_random);
      mastered.shuffle(_random);
      // Nếu có câu đã thành thạo, thỉnh thoảng mới xen 1 phần nhỏ để ôn nhẹ
      final cappedMastered = mastered.length > 2
          ? mastered.take((mastered.length / 2).ceil()).toList()
          : mastered;
      return [...needReview, ...learning, ...cappedMastered];
    }

    final unseenStatic = prioritizeByMastery(
      sameGradeAndTopic
          .where((q) => !_askedPromptsInSession.contains(q.prompt))
          .toList(),
    );

    final result = <Question>[];
    final usedPrompts = <String>{};

    // Nếu phụ huynh chọn 1 chủ đề cụ thể KHÔNG phải Toán (VD: Tiếng Việt, Tiếng Anh, TN&XH, Đố vui),
    // ưu tiên lấy tối đa các câu của đúng chủ đề đó.
    final isNonMathSingleTopic =
        mode != 'random' && mode.toLowerCase() != 'toán';

    if (isNonMathSingleTopic) {
      for (final q in unseenStatic.take(count)) {
        result.add(q);
        usedPrompts.add(q.prompt);
        _askedPromptsInSession.add(q.prompt);
      }
      // Nếu chủ đề đơn lẻ cần nhiều câu hơn kho chưa hỏi, lấy thêm câu khác trong cùng chủ đề (ưu tiên câu hay sai)
      if (result.length < count) {
        final fallbackSameTopic = prioritizeByMastery(
          sameGradeAndTopic
              .where((q) => !usedPrompts.contains(q.prompt))
              .toList(),
        );
        for (final q in fallbackSameTopic) {
          if (result.length >= count) break;
          result.add(q);
          usedPrompts.add(q.prompt);
        }
      }
    } else {
      // Chế độ Ngẫu nhiên nhiều chủ đề HOẶC chỉ môn Toán
      final ratio = mode.toLowerCase() == 'toán'
          ? 0.35
          : (profile.grade == 1 ? 0.6 : 0.4);
      final maxStatic =
          (count * ratio).ceil().clamp(0, unseenStatic.length);
      for (final q in unseenStatic.take(maxStatic)) {
        result.add(q);
        usedPrompts.add(q.prompt);
        _askedPromptsInSession.add(q.prompt);
      }
    }

    // Bù đủ số câu bằng bộ sinh Toán động (ưu tiên dạng bài bé hay sai, giảm dạng bé làm đúng nhiều).
    var guard = 0;
    while (result.length < count && guard < 120) {
      guard++;
      final weightedMode = _pickWeightedDynamicMode(mastery, result.length + guard);
      final generated = _generateDynamicQuestion(
        profile: profile,
        difficulty: targetDifficulty,
        seedIndex: result.length + guard,
        forcedMode: weightedMode,
      );
      if (!usedPrompts.contains(generated.prompt) &&
          !_askedPromptsInSession.contains(generated.prompt)) {
        result.add(generated);
        usedPrompts.add(generated.prompt);
        _askedPromptsInSession.add(generated.prompt);
      }
    }

    result.shuffle(_random);
    return result;
  }

  int _pickWeightedDynamicMode(
    Map<String, Map<String, int>> mastery,
    int seedIndex,
  ) {
    const keys = ['dyn_vc', 'dyn_dd', 'dyn_cmp', 'dyn_fill', 'dyn_mc'];
    final weights = <int>[];
    var total = 0;
    for (var i = 0; i < keys.length; i++) {
      final stats = mastery[keys[i]];
      final wrong = stats?['wrongCount'] ?? 0;
      final streak = stats?['correctStreak'] ?? 0;
      // Hay sai -> trọng số cao (tới 6), đúng liên tiếp -> trọng số thấp (1)
      final w = wrong > 0 ? (3 + wrong).clamp(3, 7) : (streak >= 2 ? 1 : 3);
      weights.add(w);
      total += w;
    }
    var roll = (_random.nextInt(total) + seedIndex) % total;
    for (var i = 0; i < weights.length; i++) {
      if (roll < weights[i]) return i;
      roll -= weights[i];
    }
    return seedIndex % 5;
  }

  Question _generateDynamicQuestion({
    required ChildProfile profile,
    required QuestionDifficulty difficulty,
    required int seedIndex,
    int? forcedMode,
  }) {
    final grade = profile.grade;
    final mode = forcedMode ?? (seedIndex % 5);

    // 1. Đếm hình trực quan (Tối ưu cho Lớp 1-2)
    if (mode == 0 && grade <= 2) {
      final emojis = ['🍎', '🍓', '⭐', '🎈', '🐥', '🌸', '🚗', '🧁'];
      final icon = emojis[_random.nextInt(emojis.length)];
      final maxEach = difficulty == QuestionDifficulty.easy ? 4 : 6;
      final a = _random.nextInt(maxEach) + 1;
      final b = _random.nextInt(maxEach) + 1;
      final ans = a + b;
      return _buildNumericChoiceQuestion(
        id: 'dyn_vc_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
        grade: grade,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'visual_count',
        prompt: 'Đếm xem có tất cả bao nhiêu hình dưới đây?',
        audioText: 'Bé hãy đếm xem có tất cả bao nhiêu hình trên màn hình nhé!',
        visualEmoji: '${icon * a}  +  ${icon * b}  =  ?',
        answer: ans,
        hintText: 'Nhóm bên trái có $a hình, đếm tiếp nhóm bên phải thêm $b hình nữa!',
      );
    }

    // 2. Kéo thả số còn thiếu vào phép tính / dãy số (Drag & Drop)
    if (mode == 1) {
      if (grade == 1) {
        final start = _random.nextInt(12) + 1;
        final ans = start + 2;
        return _buildNumericChoiceQuestion(
          id: 'dyn_dd_seq_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
          grade: grade,
          textbook: profile.textbook.code,
          week: profile.currentWeek,
          difficulty: difficulty,
          type: 'drag_drop',
          prompt: 'Kéo số còn thiếu vào ô trống: $start, ${start + 1}, [ ? ], ${start + 3}',
          audioText: 'Bé hãy đếm xuôi: $start, ${start + 1}, rồi đến số mấy? Kéo số đúng vào ô trống nhé!',
          visualEmoji: '$start ➡️ ${start + 1} ➡️ ⬜ ➡️ ${start + 3}',
          answer: ans,
          hintText: 'Đứng ngay sau số ${start + 1} là số $ans đó!',
        );
      } else {
        final a = _random.nextInt(15) + 5;
        final b = _random.nextInt(15) + 5;
        final sum = a + b;
        return _buildNumericChoiceQuestion(
          id: 'dyn_dd_math_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
          grade: grade,
          textbook: profile.textbook.code,
          week: profile.currentWeek,
          difficulty: difficulty,
          type: 'drag_drop',
          prompt: 'Kéo số thích hợp thả vào ô trống: $a + [ ? ] = $sum',
          audioText: '$a cộng mấy bằng $sum? Bé hãy kéo số đúng thả vào ô trống!',
          visualEmoji: '$a  +  ⬜  =  $sum',
          answer: b,
          hintText: 'Lấy $sum trừ đi $a sẽ ra số cần tìm là $b!',
        );
      }
    }

    // 3. So sánh > < =
    if (mode == 2) {
      final maxVal = grade == 1
          ? (difficulty == QuestionDifficulty.easy ? 10 : 20)
          : (grade == 2 ? 99 : 500);
      final a = _random.nextInt(maxVal) + 1;
      final b = _random.nextInt(maxVal) + 1;
      final correctIdx = a > b ? 0 : (a < b ? 1 : 2);
      return Question(
        id: 'dyn_cmp_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
        grade: grade,
        textbookCode: profile.textbook.code,
        week: profile.currentWeek,
        subject: 'Toán - So sánh',
        difficulty: difficulty,
        type: 'compare_math',
        prompt: 'Chọn dấu thích hợp: $a  .....  $b',
        audioText: 'Bé hãy so sánh số $a và số $b, chọn dấu lớn hơn, bé hơn hoặc bằng!',
        visualEmoji: '$a   ⬜   $b',
        options: const ['>', '<', '='],
        correctIndex: correctIdx,
        hintText: a > b
            ? '$a lớn hơn $b nên chọn dấu >.'
            : (a < b ? '$a bé hơn $b nên chọn dấu <.' : 'Hai số bằng nhau nên chọn dấu =.'),
      );
    }

    // 4 & 5. Phép tính theo đúng chương trình lớp 1..5 (tự nhập bàn phím hoặc trắc nghiệm)
    late int a;
    late int b;
    late String op;
    late int ans;

    if (grade == 1) {
      final limit = difficulty == QuestionDifficulty.easy ? 10 : 18;
      final isAdd = _random.nextBool();
      if (isAdd) {
        a = _random.nextInt(limit - 2) + 1;
        b = _random.nextInt(limit - a) + 1;
        op = '+';
        ans = a + b;
      } else {
        a = _random.nextInt(limit - 2) + 3;
        b = _random.nextInt(a - 1) + 1;
        op = '-';
        ans = a - b;
      }
    } else if (grade == 2) {
      a = _random.nextInt(45) + 10;
      b = _random.nextInt(40) + 5;
      if (_random.nextBool()) {
        op = '+';
        ans = a + b;
      } else {
        if (a < b) {
          final tmp = a;
          a = b;
          b = tmp;
        }
        op = '-';
        ans = a - b;
      }
    } else if (grade == 3) {
      a = _random.nextInt(8) + 2;
      b = _random.nextInt(8) + 2;
      op = '×';
      ans = a * b;
    } else {
      a = _random.nextInt(35) + 12;
      b = _random.nextInt(9) + 3;
      op = '×';
      ans = a * b;
    }

    if (mode == 3) {
      return Question(
        id: 'dyn_fill_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
        grade: grade,
        textbookCode: profile.textbook.code,
        week: profile.currentWeek,
        subject: 'Toán - Tự điền',
        difficulty: difficulty,
        type: 'fill_number',
        prompt: 'Dùng bàn phím điền kết quả: $a $op $b = ?',
        audioText: 'Bé hãy tính và bấm bàn phím nhập kết quả của $a ${op == '×' ? 'nhân' : op} $b nhé!',
        visualEmoji: '$a  $op  $b  =  ?',
        options: [ans.toString()],
        correctIndex: 0,
        hintText: 'Bé tính cẩn thận từng bước: $a $op $b sẽ ra $ans đó!',
      );
    }

    return _buildNumericChoiceQuestion(
      id: 'dyn_mc_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
      grade: grade,
      textbook: profile.textbook.code,
      week: profile.currentWeek,
      difficulty: difficulty,
      type: 'multiple_choice',
      prompt: 'Tính nhanh: $a $op $b = ?',
      audioText: 'Tính nhanh: $a ${op == '×' ? 'nhân' : op} $b bằng bao nhiêu?',
      visualEmoji: '$a  $op  $b  =  ?',
      answer: ans,
      hintText: 'Thử nhẩm lại phép tính $a $op $b nhé!',
    );
  }

  Question _buildNumericChoiceQuestion({
    required String id,
    required int grade,
    required String textbook,
    required int week,
    required QuestionDifficulty difficulty,
    required String type,
    required String prompt,
    required String audioText,
    required String visualEmoji,
    required int answer,
    required String hintText,
  }) {
    final optionsSet = <int>{answer};
    while (optionsSet.length < 4) {
      final delta = _random.nextInt(5) + 1;
      final candidate = _random.nextBool() ? answer + delta : (answer - delta).abs();
      optionsSet.add(candidate);
    }
    final options = optionsSet.map((e) => e.toString()).toList()..shuffle(_random);
    final correctIndex = options.indexOf(answer.toString());

    return Question(
      id: id,
      grade: grade,
      textbookCode: textbook,
      week: week,
      subject: type == 'drag_drop' ? 'Toán - Kéo thả' : 'Toán',
      difficulty: difficulty,
      type: type,
      prompt: prompt,
      audioText: audioText,
      visualEmoji: visualEmoji,
      options: options,
      correctIndex: correctIndex,
      hintText: hintText,
    );
  }

  Future<List<Question>> _loadFromAssets() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedRaw = prefs.getString(_cacheKey);
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final decoded = jsonDecode(cachedRaw) as List<dynamic>;
        return decoded
            .map((e) => Question.fromJson(e as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}

    final raw = await rootBundle.loadString('assets/data/sample_questions.json');
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => Question.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}
