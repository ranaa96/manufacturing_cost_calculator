```dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const ManufacturingApp());

class ManufacturingApp extends StatelessWidget {
  const ManufacturingApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'حساب تكلفة التصنيع',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF23445F),
          ),
          fontFamily: 'Roboto',
          inputDecorationTheme: const InputDecorationTheme(
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        home: const HomePage(),
      );
}

class PriceSettings {
  static const materials = [
    'صاج عادي',
    'صاج مجلفن',
    'استانلس',
    'ألومنيوم',
  ];

  static const labels = [
    'سعر دقيقة الليزر',
    'سعر نزلة التناية',
    'سعر متر الدهان',
    'تكلفة اللحام والتجميع للقطعة',
  ];
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;

  final picker = ImagePicker();

  final materialPrices =
      List.generate(4, (_) => TextEditingController());

  final processPrices =
      List.generate(4, (_) => TextEditingController());

  final apiKey = TextEditingController();

  final weight = TextEditingController();
  final thickness = TextEditingController();
  final width = TextEditingController();
  final height = TextEditingController();

  final quantity = TextEditingController(text: '1');
  final laserMinutes = TextEditingController(text: '0');
  final bends = TextEditingController(text: '0');
  final paintArea = TextEditingController(text: '0');
  final extraWaste = TextEditingController(text: '0');
  final profitPercent = TextEditingController(text: '25');

  String selectedMaterial = PriceSettings.materials.first;

  XFile? selectedImage;

  bool analyzing = false;

  String aiSummary = '';
  String aiCaveat = '';

  double? unitCost;
  double? totalCost;
  double? sellingPrice;

  Map<String, dynamic>? aiData;

  @override
  void initState() {
    super.initState();
    _loadPrices();
  }

  Future<void> _loadPrices() async {
    final prefs = await SharedPreferences.getInstance();

    for (var i = 0; i < 4; i++) {
      materialPrices[i].text =
          prefs.getString('material_$i') ?? '';

      processPrices[i].text =
          prefs.getString('process_$i') ?? '';
    }

    apiKey.text =
        prefs.getString('gemini_api_key') ?? '';

    if (mounted) setState(() {});
  }

  Future<void> _savePrices() async {
    final prefs = await SharedPreferences.getInstance();

    for (var i = 0; i < 4; i++) {
      await prefs.setString(
        'material_$i',
        materialPrices[i].text,
      );

      await prefs.setString(
        'process_$i',
        processPrices[i].text,
      );
    }

    await prefs.setString(
      'gemini_api_key',
      apiKey.text.trim(),
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم حفظ الأسعار والمفتاح على هذا الجهاز'),
        ),
      );
    }
  }

  double _n(TextEditingController c) {
    return double.tryParse(
          c.text.trim().replaceAll(',', '.'),
        ) ??
        0;
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await picker.pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 1800,
      );

      if (file != null && mounted) {
        setState(() {
          selectedImage = file;
          aiData = null;
          aiSummary = '';
          aiCaveat = '';
        });
      }
    } catch (e) {
      _message('تعذر فتح الصورة: $e');
    }
  }

  // Gemini model selection and retry
  Future<http.Response> _callGemini(
    String key,
    String body,
  ) async {
const models = [
  'gemini-3.5-flash-lite',
  'gemini-flash-lite-latest',
  'gemini-3.5-flash',
  'gemini-flash-latest',
  'gemini-3.6-flash',
  'gemini-3.7-flash',
];

    http.Response? last;

    for (final model in models) {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
      );

      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          last = await http
              .post(
                uri,
                headers: {
                  'Content-Type': 'application/json',
                  'x-goog-api-key': key,
                },
                body: body,
              )
              .timeout(const Duration(seconds: 90));

          if (last.statusCode == 200) {
            return last;
          }

          if (last.statusCode == 404) break;

          if (last.statusCode == 429 ||
              last.statusCode == 503 ||
              last.statusCode >= 500) {
            await Future.delayed(
              Duration(seconds: 2 * (attempt + 1)),
            );
            continue;
          }

          return last;
        } catch (e) {
          if (attempt == 2) rethrow;

          await Future.delayed(
            const Duration(seconds: 2),
          );
        }
      }
    }

    return last ?? http.Response(
      'All Gemini models failed',
      503,
    );
  }

  Future<void> _analyzeImage() async {
    if (selectedImage == null) {
      _message('اختاري صورة المنتج أولاً');
      return;
    }

    final key = apiKey.text.trim();

    if (key.isEmpty) {
      _message(
        'أضيفي Gemini API Key من تبويب الأسعار والإعدادات أولاً',
      );

      setState(() => tab = 1);
      return;
    }

    setState(() {
      analyzing = true;
      aiSummary = '';
      aiCaveat = '';
    });

    try {
      final bytes = await selectedImage!.readAsBytes();

      final ext =
          selectedImage!.name.toLowerCase().split('.').last;

      final mime = ext == 'png'
          ? 'image/png'
          : ext == 'webp'
              ? 'image/webp'
              : 'image/jpeg';

      const prompt = '''
أنت مساعد فني متخصص في تصنيع منتجات الصاج والمعادن.

حلل صورة المنتج بحذر.

لا تخترع أبعاداً أو أوزاناً أو سمكاً غير ظاهر.

أعد JSON فقط بالمفاتيح التالية:

{
"product_description":"وصف مختصر بالعربية",
"material_guess":"صاج عادي أو صاج مجلفن أو استانلس أو ألومنيوم أو غير واضح",
"thickness_mm":null,
"width_mm":null,
"height_mm":null,
"laser_minutes_estimate":null,
"bend_count_estimate":null,
"paint_area_m2_estimate":null,
"confidence":"منخفض أو متوسط أو مرتفع",
"missing_information":["معلومات يلزم سؤال المستخدم عنها"],
"notes":"ملاحظات فنية بالعربية"
}

لا تستنتج المقاسات من المنظور أو الصورة وحدها.

اترك القيم الرقمية null إذا لم يمكن تقديرها بثقة.

أزمنة الليزر ومساحة الدهان تقديرات أولية وليست قياسات مؤكدة.

لا تحسب تكلفة أو سعر بيع.
''';

      final body = jsonEncode({
        'contents': [
          {
            'parts': [
              {
                'inline_data': {
                  'mime_type': mime,
                  'data': base64Encode(bytes),
                },
              },
              {'text': prompt},
            ],
          },
        ],
        'generationConfig': {
          'responseMimeType': 'application/json',
          'temperature': 0.2,
        },
      });

      final response = await _callGemini(key, body);

      if (response.statusCode < 200 ||
          response.statusCode >= 300) {
        throw Exception(
          'Gemini API (${response.statusCode}): ${response.body}',
        );
      }

      final root =
          jsonDecode(response.body) as Map<String, dynamic>;

      final candidates = root['candidates'] as List?;

      if (candidates == null || candidates.isEmpty) {
        throw Exception(
          'لم يرجع AI نتيجة. جربي صورة أوضح.',
        );
      }

      final parts =
          candidates.first['content']?['parts'] as List? ?? [];

      final resultText = parts
          .map((p) => p['text'] ?? '')
          .join('\n')
          .trim();

      final clean = resultText
          .replaceAll('```json', '')
          .replaceAll('```', '')
          .trim();

      final parsed =
          jsonDecode(clean) as Map<String, dynamic>;

      _applyAiSuggestions(parsed);

      if (mounted) {
        setState(() {
          aiData = parsed;

          aiSummary =
              (parsed['product_description'] ?? 'تم تحليل الصورة')
                  .toString();

          aiCaveat =
              'درجة الثقة: ${parsed['confidence'] ?? 'غير محددة'} — راجعي كل القيم قبل اعتمادها.';
        });
      }
    } catch (e) {
      _message(
        'حصلت مشكلة أثناء التحليل: ${e.toString().replaceFirst('Exception: ', '')}',
      );
    } finally {
      if (mounted) {
        setState(() => analyzing = false);
      }
    }
  }

  void _applyAiSuggestions(
    Map<String, dynamic> data,
  ) {
    final material =
        (data['material_guess'] ?? '').toString();

    if (PriceSettings.materials.contains(material)) {
      selectedMaterial = material;
    }

    void fill(
      TextEditingController c,
      dynamic value,
    ) {
      if (value is num) {
        c.text = value.toString();
      }
    }

    fill(thickness, data['thickness_mm']);
    fill(width, data['width_mm']);
    fill(height, data['height_mm']);
    fill(laserMinutes, data['laser_minutes_estimate']);
    fill(bends, data['bend_count_estimate']);
    fill(paintArea, data['paint_area_m2_estimate']);
  }

  void _calculate() {
    final materialIndex =
        PriceSettings.materials.indexOf(selectedMaterial);

    final kgPrice = _n(materialPrices[materialIndex]);

    final laser =
        _n(laserMinutes) * _n(processPrices[0]);

    final bending =
        _n(bends) * _n(processPrices[1]);

    final painting =
        _n(paintArea) * _n(processPrices[2]);

    final assembly = _n(processPrices[3]);

    final rawMaterial = _n(weight) * kgPrice;

    final base =
        rawMaterial + laser + bending + painting + assembly;

    final one =
        base + base * (_n(extraWaste) / 100);

    final qty = _n(quantity) <= 0 ? 1 : _n(quantity);

    setState(() {
      unitCost = one;
      totalCost = one * qty;

      sellingPrice =
          one * (1 + _n(profitPercent) / 100);
    });
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final c in [
      ...materialPrices,
      ...processPrices,
      apiKey,
      weight,
      thickness,
      width,
      height,
      quantity,
      laserMinutes,
      bends,
      paintArea,
      extraWaste,
      profitPercent,
    ]) {
      c.dispose();
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('حساب تكلفة التصنيع'),
        centerTitle: true,
      ),
      body: IndexedStack(
        index: tab,
        children: [
          _calculator(),
          _settings(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (v) {
          setState(() => tab = v);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.calculate_outlined),
            label: 'حساب تكلفة',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune),
            label: 'الأسعار والإعدادات',
          ),
        ],
      ),
    );
  }

  Widget _calculator() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'بيانات المنتج',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),

        const SizedBox(height: 12),

        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Row(
                  children: [
                    Icon(Icons.auto_awesome),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'تحليل المنتج بالذكاء الاصطناعي',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 6),

                const Text(
                  'ارفعي صورة واضحة للمنتج. Gemini يساعد في وصفه واقتراح بيانات مبدئية، ثم راجعيها قبل الحساب.',
                ),

                if (selectedImage != null) ...[
                  const SizedBox(height: 10),

                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(
                      File(selectedImage!.path),
                      height: 190,
                      fit: BoxFit.contain,
                    ),
                  ),

                  Text(
                    selectedImage!.name,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12),
                  ),
                ],

                const SizedBox(height: 10),

                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () =>
                          _pickImage(ImageSource.gallery),
                      icon: const Icon(
                        Icons.photo_library_outlined,
                      ),
                      label: const Text('اختيار صورة'),
                    ),

                    OutlinedButton.icon(
                      onPressed: () =>
                          _pickImage(ImageSource.camera),
                      icon: const Icon(
                        Icons.camera_alt_outlined,
                      ),
                      label: const Text('تصوير المنتج'),
                    ),
                  ],
                ),

                const SizedBox(height: 8),

                FilledButton.icon(
                  onPressed:
                      analyzing ? null : _analyzeImage,
                  icon: analyzing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                          ),
                        )
                      : const Icon(Icons.auto_awesome),
                  label: Text(
                    analyzing
                        ? 'جاري تحليل الصورة...'
                        : 'حلل الصورة بالـ AI',
                  ),
                ),

                if (aiData != null) ...[
                  const Divider(height: 24),

                  Text(
                    aiSummary,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  const SizedBox(height: 4),

                  Text(
                    aiCaveat,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Colors.deepOrange,
                    ),
                  ),

                  _aiLine(
                    'الخامة المقترحة',
                    aiData!['material_guess'],
                  ),

                  _aiLine(
                    'السمك',
                    aiData!['thickness_mm'],
                    suffix: ' مم',
                  ),

                  _aiLine(
                    'العرض',
                    aiData!['width_mm'],
                    suffix: ' مم',
                  ),

                  _aiLine(
                    'الارتفاع',
                    aiData!['height_mm'],
                    suffix: ' مم',
                  ),

                  _aiLine(
                    'دقائق الليزر التقديرية',
                    aiData!['laser_minutes_estimate'],
                  ),

                  _aiLine(
                    'عدد نزلات التناية المقترح',
                    aiData!['bend_count_estimate'],
                  ),

                  _aiLine(
                    'مساحة الدهان التقديرية',
                    aiData!['paint_area_m2_estimate'],
                    suffix: ' م²',
                  ),

                  if ((aiData!['notes'] ?? '')
                      .toString()
                      .isNotEmpty)
                    Text('ملاحظات: ${aiData!['notes']}'),

                  if (aiData!['missing_information'] is List &&
                      (aiData!['missing_information'] as List)
                          .isNotEmpty)
                    Text(
                      'معلومات ناقصة: ${(aiData!['missing_information'] as List).join('، ')}',
                    ),

                  const SizedBox(height: 6),

                  const Text(
                    'تم نقل الاقتراحات الرقمية إلى الخانات ويمكنك تعديلها. الوزن لا يستنتج من الصورة ويجب إدخاله يدوياً.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        DropdownButtonFormField<String>(
          value: selectedMaterial,
          decoration: const InputDecoration(
            labelText: 'نوع الخامة',
          ),
          items: PriceSettings.materials
              .map(
                (m) => DropdownMenuItem(
                  value: m,
                  child: Text(m),
                ),
              )
              .toList(),
          onChanged: (v) {
            setState(() {
              selectedMaterial =
                  v ?? selectedMaterial;
            });
          },
        ),

        const SizedBox(height: 10),

        _field(thickness, 'سمك الخامة (مم)', 'مثال: 1.5'),
        _field(width, 'العرض (مم)', 'أدخلي المقاس المؤكد'),
        _field(height, 'الارتفاع (مم)', 'أدخلي المقاس المؤكد'),

        _field(
          weight,
          'وزن الخامة المستخدمة للقطعة (كجم)',
          'يُدخل يدوياً؛ AI لا يحدده من الصورة',
        ),

        _field(quantity, 'الكمية المطلوبة', '1'),

        const Divider(height: 28),

        const Text(
          'بيانات التشغيل',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),

        const SizedBox(height: 10),

        _field(laserMinutes, 'دقائق الليزر للقطعة', '0'),
        _field(bends, 'عدد نزلات التناية للقطعة', '0'),
        _field(paintArea, 'مساحة الدهان بالمتر المربع', '0'),
        _field(extraWaste, 'نسبة الهالك %', '0'),
        _field(profitPercent, 'نسبة الربح %', '25'),

        const SizedBox(height: 14),

        FilledButton.icon(
          onPressed: _calculate,
          icon: const Icon(Icons.calculate),
          label: const Text('احسب التكلفة'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
          ),
        ),

        if (unitCost != null) ...[
          const SizedBox(height: 16),

          Card(
            color: Theme.of(context)
                .colorScheme
                .surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'نتيجة الحساب',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),

                  _result('تكلفة القطعة', unitCost!),

                  _result(
                    'تكلفة الكمية بالكامل',
                    totalCost!,
                  ),

                  _result(
                    'سعر بيع القطعة المقترح',
                    sellingPrice!,
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _aiLine(
    String label,
    dynamic value, {
    String suffix = '',
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(
            value == null ? 'غير محدد' : '$value$suffix',
            style: const TextStyle(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _settings() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'إعدادات الأسعار والذكاء الاصطناعي',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),

        const SizedBox(height: 6),

        const Text(
          'الأسعار تُحفظ على هذا الجهاز وتُستخدم تلقائياً في الحسابات.',
        ),

        const SizedBox(height: 16),

        const Text(
          'أسعار الخامات – جنيه / كجم',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),

        for (var i = 0; i < 4; i++)
          _field(
            materialPrices[i],
            PriceSettings.materials[i],
            'السعر لكل كجم',
          ),

        const Divider(height: 28),

        const Text(
          'أسعار التشغيل',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),

        for (var i = 0; i < 4; i++)
          _field(
            processPrices[i],
            PriceSettings.labels[i],
            'السعر بالجنيه',
          ),

        const Divider(height: 28),

        const Text(
          'ربط Gemini AI',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),

        const Text(
          'لتحليل الصور، أنشئي مفتاح API من Google AI Studio والصقيه هنا. سيُحفظ على جهازك فقط.',
        ),

        const SizedBox(height: 8),

        TextField(
          controller: apiKey,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: 'Gemini API Key',
            hintText: 'AIza...',
          ),
        ),

        const SizedBox(height: 6),

        TextButton.icon(
          onPressed: () {
            _message(
              'افتحي https://aistudio.google.com/app/apikey لإنشاء مفتاح API',
            );
          },
          icon: const Icon(Icons.open_in_new),
          label: const Text(
            'مكان إنشاء مفتاح Gemini API',
          ),
        ),

        const Text(
          'تنبيه: المفتاح محفوظ محلياً في إعدادات التطبيق وليس داخل ملفات GitHub. لا تشاركيه مع أحد. للاستخدام التجاري متعدد المستخدمين يُفضّل نقله إلى خادم آمن.',
          style: TextStyle(
            fontSize: 12,
            color: Colors.deepOrange,
          ),
        ),

        const SizedBox(height: 16),

        FilledButton.icon(
          onPressed: _savePrices,
          icon: const Icon(Icons.save),
          label: const Text('حفظ الأسعار والمفتاح'),
        ),
      ],
    );
  }

  Widget _field(
    TextEditingController c,
    String label,
    String hint,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: c,
        keyboardType:
            const TextInputType.numberWithOptions(
          decimal: true,
        ),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
        ),
      ),
    );
  }

  Widget _result(String label, double value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Text(
            '${value.toStringAsFixed(2)} ج.م',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
