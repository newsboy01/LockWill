import 'dart:convert';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/child_profile.dart';
import '../models/question.dart';

class CurriculumService {
  static const _cacheKey = 'lockwill_remote_questions_cache_v3';
  static const _masteryKey = 'lockwill_question_mastery_v1';
  static const _recentStaticIdsKey = 'lockwill_recent_static_ids_v1';
  static const _recentDynPromptsKey = 'lockwill_recent_dyn_prompts_v1';
  List<Question>? _cachedQuestions;
  final Set<String> _askedPromptsInSession = <String>{};
  final Random _random = Random();

  Future<List<String>> _loadStringList(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList(key) ?? <String>[];
    } catch (_) {
      return <String>[];
    }
  }

  Future<void> _saveRecentList(
    String key,
    List<String> existing,
    Iterable<String> newlyAdded,
    int maxLen,
  ) async {
    try {
      final added = newlyAdded.toList();
      if (added.isEmpty) return;
      final merged = List<String>.from(existing)
        ..removeWhere((e) => added.contains(e))
        ..addAll(added);
      if (merged.length > maxLen) {
        merged.removeRange(0, merged.length - maxLen);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, merged);
    } catch (_) {}
  }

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
    final recentStaticList = await _loadStringList(_recentStaticIdsKey);
    final recentDynList = await _loadStringList(_recentDynPromptsKey);
    final recentStaticSet = recentStaticList.toSet();
    final recentDynSet = recentDynList.toSet();
    final recentIndex = <String, int>{
      for (var i = 0; i < recentStaticList.length; i++) recentStaticList[i]: i,
    };

    // Lọc câu tĩnh cùng lớp + đúng chủ đề phụ huynh chọn.
    final sameGradeAndTopic = all
        .where((q) =>
            q.grade == profile.grade && _matchesSubjectMode(q, mode))
        .toList();

    // Phân 4 tầng ưu tiên kết hợp Độ mới (chưa hỏi ở các phiên trước) + Độ thành thạo:
    // 1. Câu CHƯA từng hỏi gần đây & chưa thành thạo (hoặc từng làm sai) -> Ưu tiên cao nhất
    // 2. Câu CHƯA từng hỏi gần đây & đã thành thạo -> Giữ sự mới mẻ
    // 3. Câu đã hỏi trước đây nhưng bé từng làm sai -> Ôn lại theo thứ tự cũ nhất trước
    // 4. Các câu cũ còn lại -> Xếp theo thứ tự đã hỏi lâu nhất trước (tránh lặp phiên liền kề)
    List<Question> prioritizeByFreshnessAndMastery(List<Question> items) {
      final freshLearning = <Question>[];
      final freshMastered = <Question>[];
      final needReviewOlder = <Question>[];
      final olderRecent = <Question>[];

      for (final q in items) {
        final stats = mastery[_masteryKeyForId(q.id)];
        final wrong = stats?['wrongCount'] ?? 0;
        final streak = stats?['correctStreak'] ?? 0;
        final seenRecently = recentStaticSet.contains(q.id);

        if (!seenRecently) {
          if (streak >= 2 && wrong == 0) {
            freshMastered.add(q);
          } else {
            freshLearning.add(q);
          }
        } else if (wrong > 0) {
          needReviewOlder.add(q);
        } else {
          olderRecent.add(q);
        }
      }

      freshLearning.shuffle(_random);
      freshMastered.shuffle(_random);
      needReviewOlder.sort(
        (a, b) => (recentIndex[a.id] ?? 0).compareTo(recentIndex[b.id] ?? 0),
      );
      olderRecent.sort(
        (a, b) => (recentIndex[a.id] ?? 0).compareTo(recentIndex[b.id] ?? 0),
      );

      final cappedMastered = freshMastered.length > 3
          ? freshMastered.take((freshMastered.length * 0.7).ceil()).toList()
          : freshMastered;
      return [
        ...freshLearning,
        ...cappedMastered,
        ...needReviewOlder,
        ...olderRecent,
      ];
    }

    final unseenStatic = prioritizeByFreshnessAndMastery(
      sameGradeAndTopic
          .where((q) => !_askedPromptsInSession.contains(q.prompt))
          .toList(),
    );

    final result = <Question>[];
    final usedPrompts = <String>{};
    final pickedStaticIds = <String>[];
    final pickedDynPrompts = <String>[];

    // Nếu phụ huynh chọn 1 chủ đề cụ thể KHÔNG phải Toán (VD: Tiếng Việt, Tiếng Anh, TN&XH, Đố vui),
    // ưu tiên lấy tối đa các câu của đúng chủ đề đó.
    final isNonMathSingleTopic =
        mode != 'random' && mode.toLowerCase() != 'toán';

    if (isNonMathSingleTopic) {
      for (final q in unseenStatic.take(count)) {
        result.add(q);
        usedPrompts.add(q.prompt);
        _askedPromptsInSession.add(q.prompt);
        pickedStaticIds.add(q.id);
      }
      // Nếu chủ đề đơn lẻ cần nhiều câu hơn kho chưa hỏi trong phiên, lấy tiếp theo thứ tự cũ nhất trước
      if (result.length < count) {
        final fallbackSameTopic = prioritizeByFreshnessAndMastery(
          sameGradeAndTopic
              .where((q) => !usedPrompts.contains(q.prompt))
              .toList(),
        );
        for (final q in fallbackSameTopic) {
          if (result.length >= count) break;
          result.add(q);
          usedPrompts.add(q.prompt);
          pickedStaticIds.add(q.id);
        }
      }
      // Nếu vẫn chưa đủ câu (VD: chủ đề đơn lẻ ít câu), xoay vòng lại chính chủ đề đó thay vì chèn nhầm môn Toán.
      if (result.length < count && sameGradeAndTopic.isNotEmpty) {
        final pool = List<Question>.from(sameGradeAndTopic)..shuffle(_random);
        var idx = 0;
        while (result.length < count) {
          final q = pool[idx % pool.length];
          result.add(q);
          idx++;
        }
      }
    } else {
      // Chế độ Ngẫu nhiên nhiều chủ đề HOẶC chỉ môn Toán
      final ratio = mode.toLowerCase() == 'toán'
          ? 0.35
          : (profile.isPreschool ? 0.75 : (profile.grade == 1 ? 0.7 : 0.4));
      final maxStatic =
          (count * ratio).ceil().clamp(0, unseenStatic.length);
      for (final q in unseenStatic.take(maxStatic)) {
        result.add(q);
        usedPrompts.add(q.prompt);
        _askedPromptsInSession.add(q.prompt);
        pickedStaticIds.add(q.id);
      }
      if (result.length < (count * ratio).ceil() &&
          sameGradeAndTopic.isNotEmpty) {
        final fallbackOlder = prioritizeByFreshnessAndMastery(
          sameGradeAndTopic
              .where((q) => !usedPrompts.contains(q.prompt))
              .toList(),
        );
        final targetStatic = (count * ratio).ceil();
        for (final q in fallbackOlder) {
          if (result.length >= targetStatic) break;
          result.add(q);
          usedPrompts.add(q.prompt);
          pickedStaticIds.add(q.id);
        }
      }
    }

    // Chỉ bù bằng bộ sinh Toán động khi ở chế độ Ngẫu nhiên/Toán HOẶC chủ đề đó chưa có câu tĩnh nào.
    if (!isNonMathSingleTopic || sameGradeAndTopic.isEmpty) {
      final g1ModeBag = List<int>.generate(10, (i) => i)..shuffle(_random);
      var g1Cursor = 0;
      var guard = 0;
      while (result.length < count && guard < 150) {
        guard++;
        final int? chosenMode;
        if (profile.grade == 1) {
          chosenMode = g1ModeBag[g1Cursor % g1ModeBag.length];
          g1Cursor++;
        } else {
          chosenMode = _pickWeightedDynamicMode(mastery, result.length + guard);
        }
        final generated = _generateDynamicQuestion(
          profile: profile,
          difficulty: targetDifficulty,
          seedIndex: result.length + guard,
          forcedMode: chosenMode,
        );
        final allowRecentFallback = guard > 80;
        if (!usedPrompts.contains(generated.prompt) &&
            !_askedPromptsInSession.contains(generated.prompt) &&
            (allowRecentFallback || !recentDynSet.contains(generated.prompt))) {
          result.add(generated);
          usedPrompts.add(generated.prompt);
          _askedPromptsInSession.add(generated.prompt);
          pickedDynPrompts.add(generated.prompt);
        }
      }
    }

    await _saveRecentList(_recentStaticIdsKey, recentStaticList, pickedStaticIds, 90);
    await _saveRecentList(_recentDynPromptsKey, recentDynList, pickedDynPrompts, 50);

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
    if (grade <= -1) {
      return _generatePreschool4Question(
        profile: profile,
        difficulty: difficulty,
        seedIndex: seedIndex,
        forcedMode: forcedMode,
      );
    }
    if (grade == 0) {
      return _generatePreschool5Question(
        profile: profile,
        difficulty: difficulty,
        seedIndex: seedIndex,
        forcedMode: forcedMode,
      );
    }
    if (grade == 1) {
      return _generateGrade1DynamicQuestion(
        profile: profile,
        difficulty: difficulty,
        seedIndex: seedIndex,
        forcedMode: forcedMode,
      );
    }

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

  Question _generatePreschool4Question({
    required ChildProfile profile,
    required QuestionDifficulty difficulty,
    required int seedIndex,
    int? forcedMode,
  }) {
    final mode = (forcedMode ?? seedIndex) % 3;
    const itemPool = [
      ('🍎', 'quả táo'),
      ('🍓', 'quả dâu'),
      ('⭐', 'ngôi sao'),
      ('🐥', 'chú vịt'),
      ('🐶', 'bạn cún'),
      ('🐱', 'bạn mèo'),
      ('🎈', 'bóng bay'),
      ('🚗', 'ô tô'),
    ];

    if (mode == 0) {
      final picked = itemPool[_random.nextInt(itemPool.length)];
      final maxCount = difficulty == QuestionDifficulty.easy ? 4 : 5;
      final ans = _random.nextInt(maxCount) + 1;
      return _buildNumericChoiceQuestion(
        id: 'dyn_vc_mg4_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
        grade: -1,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'visual_count',
        prompt: 'Đếm xem có bao nhiêu ${picked.$2} trên màn hình nhé?',
        audioText: 'Bé hãy đếm xem có tất cả bao nhiêu ${picked.$2} nhé!',
        visualEmoji: picked.$1 * ans,
        answer: ans,
        hintText: 'Bé chỉ tay đếm từng hình từ 1 đến $ans nhé!',
        minOption: 1,
        maxOption: 5,
      );
    }

    if (mode == 1) {
      final picked = itemPool[_random.nextInt(itemPool.length)];
      final ans = _random.nextInt(5) + 1;
      return _buildNumericChoiceQuestion(
        id: 'dyn_dd_mg4_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
        grade: -1,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'drag_drop',
        prompt: 'Kéo số đúng bằng số ${picked.$2} vào ô trống nhé!',
        audioText: 'Có mấy ${picked.$2} đây nhỉ? Bé hãy chọn số đúng thả vào ô trống!',
        visualEmoji: '${picked.$1 * ans}  ➡️  ⬜',
        answer: ans,
        hintText: 'Mình đếm được $ans ${picked.$2}, hãy tìm đúng số $ans nhé!',
        minOption: 1,
        maxOption: 5,
      );
    }

    final idxA = _random.nextInt(itemPool.length);
    var idxB = _random.nextInt(itemPool.length);
    if (idxB == idxA) idxB = (idxA + 1) % itemPool.length;
    final itemA = itemPool[idxA];
    final itemB = itemPool[idxB];

    final countA = _random.nextInt(5) + 1;
    var countB = _random.nextInt(5) + 1;
    if (countB == countA) countB = (countA % 5) + 1;
    final aIsMore = countA > countB;

    return Question(
      id: 'dyn_mc_mg4_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
      grade: -1,
      textbookCode: profile.textbook.code,
      week: profile.currentWeek,
      subject: 'Toán - So sánh',
      difficulty: difficulty,
      type: 'multiple_choice',
      prompt: 'Nhóm nào có NHIỀU HƠN?',
      audioText:
          'Bên trái là ${itemA.$2}, bên phải là ${itemB.$2}. Nhóm nào có số lượng nhiều hơn?',
      visualEmoji: '${itemA.$1 * countA}   🆚   ${itemB.$1 * countB}',
      options: ['${itemA.$1} Nhóm ${itemA.$2}', '${itemB.$1} Nhóm ${itemB.$2}'],
      correctIndex: aIsMore ? 0 : 1,
      hintText: aIsMore
          ? 'Nhóm ${itemA.$2} có $countA hình, nhiều hơn nhóm ${itemB.$2} ($countB hình)!'
          : 'Nhóm ${itemB.$2} có $countB hình, nhiều hơn nhóm ${itemA.$2} ($countA hình)!',
    );
  }

  Question _generatePreschool5Question({
    required ChildProfile profile,
    required QuestionDifficulty difficulty,
    required int seedIndex,
    int? forcedMode,
  }) {
    final mode = (forcedMode ?? seedIndex) % 4;
    const emojis = ['🍎', '🍓', '⭐', '🎈', '🐥', '🌸', '🚗', '🧁'];

    if (mode == 0) {
      final icon = emojis[_random.nextInt(emojis.length)];
      final maxEach = difficulty == QuestionDifficulty.easy ? 4 : 5;
      final a = _random.nextInt(maxEach) + 1;
      final b = _random.nextInt(maxEach) + 1;
      final ans = a + b;
      return _buildNumericChoiceQuestion(
        id: 'dyn_vc_mg5_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
        grade: 0,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'visual_count',
        prompt: 'Đếm xem có tất cả bao nhiêu hình dưới đây?',
        audioText: 'Bé hãy đếm gộp hai nhóm xem có tất cả bao nhiêu hình nhé!',
        visualEmoji: '${icon * a}  +  ${icon * b}  =  ?',
        answer: ans,
        hintText: 'Bên trái có $a hình, đếm tiếp thêm $b hình bên phải thành $ans hình!',
        minOption: 1,
        maxOption: 10,
      );
    }

    if (mode == 1) {
      final start = _random.nextInt(7) + 1;
      final ans = start + 2;
      return _buildNumericChoiceQuestion(
        id: 'dyn_dd_mg5_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
        grade: 0,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'drag_drop',
        prompt:
            'Kéo số còn thiếu vào ô trống: $start, ${start + 1}, [ ? ], ${start + 3}',
        audioText:
            'Bé hãy đếm tiếp: $start, ${start + 1}, rồi đến số mấy? Kéo số đúng vào ô trống nhé!',
        visualEmoji: '$start ➡️ ${start + 1} ➡️ ⬜ ➡️ ${start + 3}',
        answer: ans,
        hintText: 'Đếm tiếp ngay sau số ${start + 1} là số $ans đó bé!',
        minOption: 1,
        maxOption: 10,
      );
    }

    if (mode == 2) {
      final a = _random.nextInt(10) + 1;
      final b = _random.nextInt(10) + 1;
      final correctIdx = a > b ? 0 : (a < b ? 1 : 2);
      return Question(
        id: 'dyn_cmp_mg5_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
        grade: 0,
        textbookCode: profile.textbook.code,
        week: profile.currentWeek,
        subject: 'Toán - So sánh',
        difficulty: difficulty,
        type: 'compare_math',
        prompt: 'So sánh hai số: $a  .....  $b',
        audioText:
            'Bé hãy so sánh số $a và số $b, chọn dấu lớn hơn, bé hơn hoặc bằng nhé!',
        visualEmoji: '$a   ⬜   $b',
        options: const ['>', '<', '='],
        correctIndex: correctIdx,
        hintText: a > b
            ? '$a lớn hơn $b nên mình chọn dấu >.'
            : (a < b ? '$a bé hơn $b nên chọn dấu <.' : 'Hai số bằng nhau nên chọn dấu =.'),
      );
    }

    final icon = emojis[_random.nextInt(emojis.length)];
    final a = _random.nextInt(5) + 1;
    final b = _random.nextInt(5) + 1;
    final ans = a + b;
    return _buildNumericChoiceQuestion(
      id: 'dyn_mc_mg5_${DateTime.now().microsecondsSinceEpoch}_$seedIndex',
      grade: 0,
      textbook: profile.textbook.code,
      week: profile.currentWeek,
      difficulty: difficulty,
      type: 'multiple_choice',
      prompt: 'Bé tính gộp: $a + $b bằng mấy?',
      audioText: 'Có $a hình thêm $b hình nữa thì được tất cả mấy hình?',
      visualEmoji: '${icon * a}  +  ${icon * b}  =  ?',
      answer: ans,
      hintText: 'Giơ $a ngón tay, thêm $b ngón tay nữa rồi đếm nhé: đáp án là $ans!',
      minOption: 1,
      maxOption: 10,
    );
  }

  /// Bộ sinh câu hỏi Toán & Tư duy Lớp 1 gồm 10 dạng phong phú (đếm, dãy số, điền số thiếu,
  /// so sánh, nhập bàn phím, toán lời văn, xem giờ đồng hồ, chục & đơn vị, số liền trước/sau, tính nhẩm 2 bước).
  Question _generateGrade1DynamicQuestion({
    required ChildProfile profile,
    required QuestionDifficulty difficulty,
    required int seedIndex,
    int? forcedMode,
  }) {
    final mode = (forcedMode ?? seedIndex) % 10;
    final ts = DateTime.now().microsecondsSinceEpoch;
    const emojis = ['🍎', '🍓', '⭐', '🎈', '🐥', '🌸', '🚗', '🧁'];

    // 0: Đếm hình gộp 2 nhóm (phạm vi 10-18)
    if (mode == 0) {
      final icon = emojis[_random.nextInt(emojis.length)];
      final maxEach = difficulty == QuestionDifficulty.easy ? 5 : 9;
      final a = _random.nextInt(maxEach) + 1;
      final b = _random.nextInt(maxEach) + 1;
      final ans = a + b;
      return _buildNumericChoiceQuestion(
        id: 'dyn_vc_g1_${ts}_$seedIndex',
        grade: 1,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'visual_count',
        prompt: 'Đếm gộp hai nhóm xem có tất cả bao nhiêu hình?',
        audioText: 'Bé hãy đếm xem hai nhóm có tất cả bao nhiêu hình trên màn hình nhé!',
        visualEmoji: '${icon * a}  +  ${icon * b}  =  ?',
        answer: ans,
        hintText: 'Bên trái có $a hình, đếm tiếp thêm $b hình bên phải sẽ được $ans hình!',
        minOption: 2,
        maxOption: 18,
      );
    }

    // 1: Kéo thả dãy số (đếm xuôi / đếm ngược / tròn chục)
    if (mode == 1) {
      final subType = _random.nextInt(3);
      if (subType == 0) {
        final start = _random.nextInt(15) + 1;
        final ans = start + 2;
        return _buildNumericChoiceQuestion(
          id: 'dyn_dd_g1seq_${ts}_$seedIndex',
          grade: 1,
          textbook: profile.textbook.code,
          week: profile.currentWeek,
          difficulty: difficulty,
          type: 'drag_drop',
          prompt: 'Kéo số còn thiếu (đếm xuôi): $start, ${start + 1}, [ ? ], ${start + 3}',
          audioText: 'Bé đếm xuôi: $start, ${start + 1}, rồi đến số mấy?',
          visualEmoji: '$start ➡️ ${start + 1} ➡️ ⬜ ➡️ ${start + 3}',
          answer: ans,
          hintText: 'Đứng ngay sau số ${start + 1} là số $ans đó!',
          minOption: 1,
          maxOption: 25,
        );
      } else if (subType == 1) {
        final start = _random.nextInt(12) + 6;
        final ans = start - 2;
        return _buildNumericChoiceQuestion(
          id: 'dyn_dd_g1rev_${ts}_$seedIndex',
          grade: 1,
          textbook: profile.textbook.code,
          week: profile.currentWeek,
          difficulty: difficulty,
          type: 'drag_drop',
          prompt: 'Kéo số còn thiếu (đếm ngược): $start, ${start - 1}, [ ? ], ${start - 3}',
          audioText: 'Bé đếm lùi: $start, ${start - 1}, rồi đến số mấy?',
          visualEmoji: '$start ➡️ ${start - 1} ➡️ ⬜ ➡️ ${start - 3}',
          answer: ans,
          hintText: 'Đếm lùi 1 đơn vị từ ${start - 1} xuống là số $ans!',
          minOption: 1,
          maxOption: 25,
        );
      } else {
        final startTen = (_random.nextInt(6) + 1) * 10;
        final ans = startTen + 20;
        return _buildNumericChoiceQuestion(
          id: 'dyn_dd_g1ten_${ts}_$seedIndex',
          grade: 1,
          textbook: profile.textbook.code,
          week: profile.currentWeek,
          difficulty: difficulty,
          type: 'drag_drop',
          prompt: 'Kéo số tròn chục còn thiếu: $startTen, ${startTen + 10}, [ ? ], ${startTen + 30}',
          audioText: 'Đếm thêm 10: $startTen, ${startTen + 10}, rồi đến mấy chục?',
          visualEmoji: '$startTen ➡️ ${startTen + 10} ➡️ ⬜ ➡️ ${startTen + 30}',
          answer: ans,
          hintText: 'Mỗi bước tăng thêm 10, sau ${startTen + 10} là $ans!',
          minOption: 10,
          maxOption: 99,
        );
      }
    }

    // 2: Kéo thả tìm số ẩn trong phép cộng (a + [?] = sum)
    if (mode == 2) {
      final limit = difficulty == QuestionDifficulty.easy ? 10 : 18;
      final a = _random.nextInt(limit - 3) + 1;
      final b = _random.nextInt(limit - a) + 1;
      final sum = a + b;
      return _buildNumericChoiceQuestion(
        id: 'dyn_dd_g1add_${ts}_$seedIndex',
        grade: 1,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'drag_drop',
        prompt: 'Kéo số thích hợp vào ô trống: $a + [ ? ] = $sum',
        audioText: '$a cộng mấy để bằng $sum? Bé hãy chọn số đúng nhé!',
        visualEmoji: '$a  +  ⬜  =  $sum',
        answer: b,
        hintText: 'Từ $a đếm thêm mấy bước nữa tới $sum? Đáp án là $b!',
        minOption: 1,
        maxOption: 18,
      );
    }

    // 3: So sánh > < = (so sánh số hoặc so sánh phép tính với số)
    if (mode == 3) {
      if (difficulty != QuestionDifficulty.easy && _random.nextBool()) {
        final a = _random.nextInt(9) + 1;
        final b = _random.nextInt(9) + 1;
        final sum = a + b;
        final delta = _random.nextInt(3) - 1; // -1, 0, +1
        final c = max(1, sum + delta);
        final correctIdx = sum > c ? 0 : (sum < c ? 1 : 2);
        return Question(
          id: 'dyn_cmp_g1exp_${ts}_$seedIndex',
          grade: 1,
          textbookCode: profile.textbook.code,
          week: profile.currentWeek,
          subject: 'Toán - So sánh',
          difficulty: difficulty,
          type: 'compare_math',
          prompt: 'So sánh phép tính: $a + $b  .....  $c',
          audioText: 'Tính $a cộng $b rồi so sánh với số $c xem lớn hơn, bé hơn hay bằng!',
          visualEmoji: '($a + $b)   ⬜   $c',
          options: const ['>', '<', '='],
          correctIndex: correctIdx,
          hintText: 'Ta có $a + $b = $sum. So sánh $sum với $c để chọn dấu nhé!',
        );
      }
      final maxVal = difficulty == QuestionDifficulty.easy ? 20 : 99;
      final a = _random.nextInt(maxVal) + 1;
      final b = _random.nextInt(maxVal) + 1;
      final correctIdx = a > b ? 0 : (a < b ? 1 : 2);
      return Question(
        id: 'dyn_cmp_g1_${ts}_$seedIndex',
        grade: 1,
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

    // 4: Nhập bàn phím (cộng/trừ phạm vi 10-18 hoặc cộng/trừ số tròn chục)
    if (mode == 4) {
      late int a, b, ans;
      late String op;
      if (difficulty == QuestionDifficulty.hard && _random.nextBool()) {
        if (_random.nextBool()) {
          final t1 = (_random.nextInt(5) + 1) * 10;
          final t2 = (_random.nextInt(4) + 1) * 10;
          a = t1;
          b = t2;
          op = '+';
          ans = a + b;
        } else {
          final t1 = (_random.nextInt(5) + 4) * 10;
          final t2 = (_random.nextInt(3) + 1) * 10;
          a = t1;
          b = t2;
          op = '-';
          ans = a - b;
        }
      } else {
        final limit = difficulty == QuestionDifficulty.easy ? 10 : 18;
        if (_random.nextBool()) {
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
      }
      return Question(
        id: 'dyn_fill_g1_${ts}_$seedIndex',
        grade: 1,
        textbookCode: profile.textbook.code,
        week: profile.currentWeek,
        subject: 'Toán - Tự điền',
        difficulty: difficulty,
        type: 'fill_number',
        prompt: 'Dùng bàn phím điền kết quả: $a $op $b = ?',
        audioText: 'Bé hãy tính và bấm số kết quả của $a ${op == '+' ? 'cộng' : 'trừ'} $b nhé!',
        visualEmoji: '$a  $op  $b  =  ?',
        options: [ans.toString()],
        correctIndex: 0,
        hintText: 'Bé tính cẩn thận nhé: $a $op $b = $ans!',
      );
    }

    // 5: Toán lời văn tự động đa chủ đề
    if (mode == 5) {
      const stories = [
        ('🐦', 'Trên cây có', 'con chim, bay tới thêm', 'con chim nữa. Hỏi có tất cả mấy con chim?', true),
        ('🖍️', 'Trong hộp có', 'bút màu, mẹ mua thêm', 'bút màu nữa. Hỏi có tất cả mấy cái bút?', true),
        ('🍎', 'Trên đĩa có', 'quả táo, bé ăn hết', 'quả táo. Hỏi trên đĩa còn lại mấy quả táo?', false),
        ('🚗', 'Trong sân có', 'ô tô đồ chơi, bạn mượn', 'chiếc. Hỏi trong sân còn lại mấy chiếc?', false),
        ('🌸', 'Trong vườn nở', 'bông hoa, sáng nay nở thêm', 'bông nữa. Có tất cả mấy bông hoa?', true),
        ('🔮', 'Bé có', 'viên bi, bé tặng bạn', 'viên bi. Hỏi bé còn lại mấy viên bi?', false),
      ];
      final st = stories[_random.nextInt(stories.length)];
      final isAdd = st.$5;
      final limit = difficulty == QuestionDifficulty.easy ? 10 : 16;
      late int a, b, ans;
      if (isAdd) {
        a = _random.nextInt(limit - 3) + 2;
        b = _random.nextInt(limit - a) + 1;
        ans = a + b;
      } else {
        a = _random.nextInt(limit - 4) + 5;
        b = _random.nextInt(a - 1) + 1;
        ans = a - b;
      }
      return _buildNumericChoiceQuestion(
        id: 'dyn_mc_g1story_${ts}_$seedIndex',
        grade: 1,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'multiple_choice',
        prompt: '${st.$2} $a ${st.$3} $b ${st.$4}',
        audioText: '${st.$2} $a ${st.$3} $b ${st.$4}',
        visualEmoji: st.$1,
        answer: ans,
        hintText: isAdd
            ? 'Thêm vào là phép cộng: $a + $b = $ans!'
            : 'Bớt đi là phép trừ: $a - $b = $ans!',
        minOption: 1,
        maxOption: 20,
      );
    }

    // 6: Xem đồng hồ đúng giờ (1 giờ .. 12 giờ)
    if (mode == 6) {
      final hour = _random.nextInt(12) + 1;
      const clockIcons = [
        '🕛', '🕐', '🕑', '🕒', '🕓', '🕔',
        '🕕', '🕖', '🕗', '🕘', '🕙', '🕚',
      ];
      final icon = clockIcons[hour % 12];
      final optionsHours = <int>{hour};
      while (optionsHours.length < 4) {
        optionsHours.add(_random.nextInt(12) + 1);
      }
      final optList = optionsHours.map((h) => '$h giờ').toList()..shuffle(_random);
      final correctIdx = optList.indexOf('$hour giờ');
      return Question(
        id: 'dyn_mc_g1clock_${ts}_$seedIndex',
        grade: 1,
        textbookCode: profile.textbook.code,
        week: profile.currentWeek,
        subject: 'Toán - Xem giờ',
        difficulty: difficulty,
        type: 'multiple_choice',
        prompt: 'Kim ngắn chỉ số $hour, kim dài chỉ số 12. Đồng hồ đang chỉ mấy giờ?',
        audioText: 'Kim ngắn chỉ số $hour, kim dài chỉ số 12. Lúc này là mấy giờ?',
        visualEmoji: icon,
        options: optList,
        correctIndex: correctIdx,
        hintText: 'Kim dài chỉ số 12 là giờ đúng, kim ngắn chỉ số $hour nên là $hour giờ!',
      );
    }

    // 7: Cấu tạo số Chục & Đơn vị (11..99)
    if (mode == 7) {
      final tens = _random.nextInt(8) + 1;
      final ones = _random.nextInt(9) + 1;
      final number = tens * 10 + ones;
      return _buildNumericChoiceQuestion(
        id: 'dyn_mc_g1place_${ts}_$seedIndex',
        grade: 1,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'multiple_choice',
        prompt: 'Số gồm $tens chục và $ones đơn vị là số nào?',
        audioText: 'Số gồm $tens chục và $ones đơn vị viết là số nào?',
        visualEmoji: '🔟x$tens  ➕  1️⃣x$ones',
        answer: number,
        hintText: 'Hàng chục đứng trước ($tens), hàng đơn vị đứng sau ($ones) ghép thành số $number!',
        minOption: 10,
        maxOption: 99,
      );
    }

    // 8: Số liền trước / Số liền sau (2..99)
    if (mode == 8) {
      final askNext = _random.nextBool();
      final maxBase = difficulty == QuestionDifficulty.easy ? 20 : 90;
      final base = _random.nextInt(maxBase - 2) + 2;
      final ans = askNext ? base + 1 : base - 1;
      return _buildNumericChoiceQuestion(
        id: 'dyn_mc_g1adj_${ts}_$seedIndex',
        grade: 1,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'multiple_choice',
        prompt: askNext
            ? 'Số liền SAU của số $base là số nào?'
            : 'Số liền TRƯỚC của số $base là số nào?',
        audioText: askNext
            ? 'Số đứng liền ngay sau số $base là số nào?'
            : 'Số đứng liền ngay trước số $base là số nào?',
        visualEmoji: askNext ? '$base ➡️ ⬜' : '⬜ ➡️ $base',
        answer: ans,
        hintText: askNext
            ? 'Số liền sau thì lấy $base + 1 = $ans!'
            : 'Số liền trước thì lấy $base - 1 = $ans!',
        minOption: 1,
        maxOption: 99,
      );
    }

    // 9: Tính nhẩm cộng/trừ hoặc dãy 2 phép tính nhẹ
    if (difficulty != QuestionDifficulty.easy && _random.nextBool()) {
      final a = _random.nextInt(5) + 2;
      final b = _random.nextInt(5) + 1;
      final c = _random.nextInt(4) + 1;
      final ans = a + b + c;
      return _buildNumericChoiceQuestion(
        id: 'dyn_mc_g1chain_${ts}_$seedIndex',
        grade: 1,
        textbook: profile.textbook.code,
        week: profile.currentWeek,
        difficulty: difficulty,
        type: 'multiple_choice',
        prompt: 'Tính từ trái sang phải: $a + $b + $c = ?',
        audioText: 'Bé hãy tính nhẩm $a cộng $b rồi cộng tiếp $c bằng bao nhiêu?',
        visualEmoji: '$a  +  $b  +  $c  =  ?',
        answer: ans,
        hintText: 'Lấy $a + $b = ${a + b}, rồi cộng tiếp $c sẽ bằng $ans!',
        minOption: 2,
        maxOption: 18,
      );
    }

    final limit = difficulty == QuestionDifficulty.easy ? 10 : 18;
    final isAdd = _random.nextBool();
    late int a, b, ans;
    late String op;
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
    return _buildNumericChoiceQuestion(
      id: 'dyn_mc_g1_${ts}_$seedIndex',
      grade: 1,
      textbook: profile.textbook.code,
      week: profile.currentWeek,
      difficulty: difficulty,
      type: 'multiple_choice',
      prompt: 'Tính nhanh: $a $op $b = ?',
      audioText: 'Tính nhanh: $a ${op == '+' ? 'cộng' : 'trừ'} $b bằng bao nhiêu?',
      visualEmoji: '$a  $op  $b  =  ?',
      answer: ans,
      hintText: 'Thử nhẩm lại phép tính $a $op $b nhé!',
      minOption: 0,
      maxOption: 20,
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
    int minOption = 0,
    int? maxOption,
  }) {
    final optionsSet = <int>{answer};
    var attempts = 0;
    while (optionsSet.length < 4 && attempts < 50) {
      attempts++;
      int candidate;
      if (maxOption != null && maxOption - minOption <= 10) {
        candidate = minOption + _random.nextInt(maxOption - minOption + 1);
      } else {
        final delta = _random.nextInt(5) + 1;
        candidate =
            _random.nextBool() ? answer + delta : max(minOption, answer - delta);
      }
      if (maxOption == null || candidate <= maxOption) {
        if (candidate >= minOption) optionsSet.add(candidate);
      }
    }
    if (optionsSet.length < 4 && maxOption != null) {
      for (var c = minOption; c <= maxOption && optionsSet.length < 4; c++) {
        optionsSet.add(c);
      }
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
