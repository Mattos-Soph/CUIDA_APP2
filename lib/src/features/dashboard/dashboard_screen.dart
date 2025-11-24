import 'dart:math';
import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class DailyPoint {
  final DateTime date;
  final int value;
  DailyPoint({required this.date, required this.value});
}

class _LowMed {
  final int id;
  final String nome;
  final int quantidade;
  final double diasEstimados;
  _LowMed(
      {required this.id,
      required this.nome,
      required this.quantidade,
      required this.diasEstimados});
}

class _DashboardScreenState extends State<DashboardScreen> {
  final SupabaseClient supabase = Supabase.instance.client;

  bool loading = true;

  // CORREÇÃO 1: Inicialização simples e correta do DateTimeRange
  DateTimeRange period = DateTimeRange(
    start: DateTime.now().subtract(const Duration(days: 30)),
    end: DateTime.now(),
  );

  // Cores de tema
  final Color primaryColor = Colors.blue.shade700;
  final Color successColor = Colors.green.shade600;
  final Color warningColor = Colors.orange.shade700;
  final Color dangerColor = Colors.red.shade700;

  // Catálogos
  int? unidadeId;
  List<Map<String, dynamic>> medicamentos = [];

  // KPIs
  int estoqueTotal = 0;
  int entradasTotal = 0;
  int saidasTotal = 0;
  int entregasTotal = 0;
  int leiturasTotal = 0;
  int entregasAtrasadas = 0;
  int entregasComDivergencia = 0;

  // detlalhes
  Map<String, int> topMedicamentos = {};
  List<DailyPoint> movimentosSerie = [];
  List<_LowMed> medsEmFalta = [];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    setState(() => loading = true);
    await _loadUnidadeId(); // Primeiro, descobre o ID da unidade
    await _loadCatalogs();
    await _refreshAll();
    setState(() => loading = false);
  }

  Future<void> _loadUnidadeId() async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;

    try {
      final funcionarioRow = await supabase
          .from('funcionario')
          .select('id_unidade')
          .eq('funcionario_uid', uid)
          .maybeSingle();
      unidadeId = funcionarioRow?['id_unidade'] as int?;
    } catch (e) {
      print('Erro ao carregar ID da unidade: $e');
      unidadeId = null;
    }
  }

  Future<void> _loadCatalogs() async {
    try {
      final m = await supabase
          .from('medicamento')
          .select('id_medicamento, nome') as List<dynamic>?;
      medicamentos = (m ?? []).cast<Map<String, dynamic>>();
    } catch (_) {
      medicamentos = [];
    }
  }

  Future<void> _refreshAll() async {
    setState(() => loading = true);
    await Future.wait([
      _loadEstoque(),
      _loadMovimentacoes(),
      _loadEntregasResumo(),
      _loadLeiturasResumo(),
      _computeInsights(),
    ]);
    setState(() => loading = false);
  }

  // ---------- LOADS (Foco na Unidade Ativa) ----------
  Future<void> _loadEstoque() async {
    estoqueTotal = 0;
    topMedicamentos.clear();
    if (unidadeId == null) return;

    try {
      final rows = await supabase
              .from('estoque')
              .select('quantidade')
              .eq('id_unidade', unidadeId!) as List<dynamic>? ??
          [];

      for (final r in rows.cast<Map<String, dynamic>>()) {
        final qtd = (r['quantidade'] as num?)?.toInt() ?? 0;
        estoqueTotal += qtd;
      }

      if (await _tableExists('historico_scan')) {
        final hist = await supabase
                .from('historico_scan')
                .select('nome, quantidade')
                .eq('unidade_id', unidadeId!) as List<dynamic>? ??
            [];

        for (final r in hist.cast<Map<String, dynamic>>()) {
          final nome = (r['nome'] ?? 'Desconhecido').toString();
          final qtd = (r['quantidade'] as num?)?.toInt() ?? 0;
          topMedicamentos[nome] = (topMedicamentos[nome] ?? 0) + qtd;
        }
      }
    } catch (e) {
      print('Erro ao carregar estoque: $e');
    }
  }

  Future<void> _loadMovimentacoes() async {
    movimentosSerie.clear();
    entradasTotal = 0;
    saidasTotal = 0;
    if (unidadeId == null) return;

    final Map<String, int> byDay = {};

    try {
      if (await _tableExists('movimentacoes_estoque')) {
        final rows = await supabase
                .from('movimentacoes_estoque')
                .select('tipo, quantidade_movimentada, criado_em, unidade_id')
                .eq('unidade_id', unidadeId!)
                .gte('criado_em', DateFormat('yyyy-MM-dd').format(period.start))
                .lte(
                    'criado_em',
                    DateFormat('yyyy-MM-dd')
                        .format(period.end.add(const Duration(days: 1))))
                .order('criado_em', ascending: true) as List<dynamic>? ??
            [];

        for (final r in rows.cast<Map<String, dynamic>>()) {
          final dt = DateTime.tryParse(r['criado_em']?.toString() ?? '') ??
              DateTime.now();
          final tipo = r['tipo']?.toString() ?? 'entrada';
          final qtd = (r['quantidade_movimentada'] as num?)?.toInt() ?? 0;

          final key = DateFormat('yyyy-MM-dd').format(dt);
          byDay[key] = (byDay[key] ?? 0) + (tipo == 'entrada' ? qtd : -qtd);

          if (tipo == 'entrada') {
            entradasTotal += qtd;
          } else {
            saidasTotal += qtd;
          }
        }
      }

      var cursor = period.start;
      while (cursor.isBefore(period.end.add(const Duration(days: 1)))) {
        final key = DateFormat('yyyy-MM-dd').format(cursor);
        final val = byDay[key] ?? 0;
        movimentosSerie.add(DailyPoint(date: cursor, value: val));
        cursor = cursor.add(const Duration(days: 1));
      }
    } catch (e) {
      print('Erro ao carregar movimentações: $e');
    }
  }

  Future<void> _loadEntregasResumo() async {
    entregasTotal = 0;
    entregasAtrasadas = 0;
    entregasComDivergencia = 0;
    if (unidadeId == null) return;

    try {
      final rows = await supabase
                  .from('entregas')
                  .select('id, data_entrega, status')
                  .eq('id_unidade', unidadeId!) // Filtra por unidade
              as List<dynamic>? ??
          [];
      entregasTotal = rows.length;

      final today = DateTime.now();
      final List<int> entregaIds = rows.map((r) => r['id'] as int).toList();

      for (final r in rows.cast<Map<String, dynamic>>()) {
        final dataStr = r['data_entrega']?.toString();
        DateTime? de = dataStr != null ? DateTime.tryParse(dataStr) : null;
        final status = r['status']?.toString() ?? '';

        if (de != null &&
            de.isBefore(DateTime(today.year, today.month, today.day)) &&
            status.toLowerCase() != 'concluido') {
          entregasAtrasadas++;
        }
      }

      if (entregaIds.isNotEmpty && await _tableExists('itens_entrega')) {
        final itens = await supabase
                .from('itens_entrega')
                .select('quantidade, quantidade_recebida')
                .filter('entrega_id', 'in', entregaIds) as List<dynamic>? ??
            [];

        for (final it in itens.cast<Map<String, dynamic>>()) {
          final previsto = (it['quantidade'] as num?)?.toInt() ?? 0;
          final recebido = (it['quantidade_recebida'] as num?)?.toInt() ?? 0;
          if (recebido != previsto) entregasComDivergencia++;
        }
      }
    } catch (e) {
      print('Erro ao carregar resumo de entregas: $e');
    }
  }

  Future<void> _loadLeiturasResumo() async {
    leiturasTotal = 0;
    if (unidadeId == null) return;

    try {
      if (await _tableExists('historico_scan')) {
        final r = await supabase
                    .from('historico_scan')
                    .select('id')
                    .eq('unidade_id', unidadeId!) // Filtra por unidade
                as List<dynamic>? ??
            [];
        leiturasTotal = r.length;
      }
    } catch (e) {
      print('Erro ao carregar leituras: $e');
    }
  }

  Future<void> _computeInsights() async {
    medsEmFalta.clear();
    if (unidadeId == null) return;

    const threshold = 5;
    try {
      final Map<int, int> estoquePorMedicamentoId = {};
      final Map<int, double> totalSaidaPerMed = {};

      final estoqueRows = await supabase
              .from('estoque')
              .select('quantidade, id_lote')
              .eq('id_unidade', unidadeId!) as List<dynamic>? ??
          [];

      final loteRows = await supabase
              .from('lote')
              .select('id_lote, id_medicamento') as List<dynamic>? ??
          [];
      final Map<int, int> loteToMed = {
        for (var lr in loteRows.cast<Map<String, dynamic>>())
          (lr['id_lote'] as int? ?? -1): (lr['id_medicamento'] as int? ?? -1)
      };

      for (final e in estoqueRows.cast<Map<String, dynamic>>()) {
        final qtd = (e['quantidade'] as num?)?.toInt() ?? 0;
        final idl = e['id_lote'] as int? ?? -1;
        final idmed = loteToMed[idl] ?? -1;
        if (idmed > 0)
          estoquePorMedicamentoId[idmed] =
              (estoquePorMedicamentoId[idmed] ?? 0) + qtd;
      }

      final daysWindow = 30;
      final cutoff = DateTime.now().subtract(Duration(days: daysWindow));

      if (await _tableExists('movimentacoes_estoque')) {
        final rows = await supabase
                .from('movimentacoes_estoque')
                .select(
                    'medicamento_id, tipo, quantidade_movimentada, criado_em')
                .eq('unidade_id', unidadeId!)
                .gte(
                    'criado_em',
                    DateFormat('yyyy-MM-dd')
                        .format(cutoff)) as List<dynamic>? ??
            [];

        for (final r in rows.cast<Map<String, dynamic>>()) {
          final tipo = r['tipo']?.toString() ?? 'entrada';
          final medId = r['medicamento_id'] as int? ?? -1;
          final qtd = (r['quantidade_movimentada'] as num?)?.toInt() ?? 0;

          if (tipo.toLowerCase().contains('saida') && medId > 0) {
            totalSaidaPerMed[medId] = (totalSaidaPerMed[medId] ?? 0.0) + qtd;
          }
        }
      }

      for (final med in medicamentos) {
        final medId = med['id_medicamento'] as int;
        final nome = med['nome']?.toString() ?? 'Medicamento $medId';
        final qtd = estoquePorMedicamentoId[medId] ?? 0;
        final totalSaida = totalSaidaPerMed[medId] ?? 0.0;
        final daily = totalSaida / daysWindow;
        final daysRemaining = daily <= 0 ? double.infinity : (qtd / daily);

        if (qtd <= threshold || daysRemaining <= 7.0) {
          medsEmFalta.add(_LowMed(
              id: medId,
              nome: nome,
              quantidade: qtd,
              diasEstimados: daysRemaining));
        }
      }

      for (final med in medicamentos) {
        final idm = med['id_medicamento'] as int;
        if (!estoquePorMedicamentoId.containsKey(idm)) {
          final nome = med['nome']?.toString() ?? 'Medicamento $idm';
          if (!medsEmFalta.any((m) => m.id == idm)) {
            medsEmFalta.add(
                _LowMed(id: idm, nome: nome, quantidade: 0, diasEstimados: 0));
          }
        }
      }

      medsEmFalta.sort((a, b) {
        final da = a.diasEstimados.isInfinite || a.diasEstimados < 0
            ? double.infinity
            : a.diasEstimados;
        final db = b.diasEstimados.isInfinite || b.diasEstimados < 0
            ? double.infinity
            : b.diasEstimados;
        return da.compareTo(db);
      });

      medsEmFalta = medsEmFalta.toSet().toList();
    } catch (e) {
      print('Erro ao computar insights: $e');
    }
  }

  // ---------- HELPERS ----------
  Future<bool> _tableExists(String name) async {
    try {
      await supabase.from(name).select().limit(1);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------- UI: charts & cards ----------

  Widget _kpisRow() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        _kpi('Entradas', entradasTotal.toString(), successColor),
        const SizedBox(width: 12),
        _kpi('Saídas', saidasTotal.toString(), dangerColor),
        const SizedBox(width: 12),
        _kpi('Total Entregas', entregasTotal.toString(), primaryColor),
        const SizedBox(width: 12),
        _kpi('Atrasadas', entregasAtrasadas.toString(), warningColor),
        const SizedBox(width: 12),
        _kpi('Divergência', entregasComDivergencia.toString(), dangerColor),
      ]),
    );
  }

  Widget _kpi(String title, String value, Color color) {
    return SizedBox(
      width: 140,
      child: Card(
        elevation: 4,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: TextStyle(
                    color: Colors.grey.shade600,
                    fontSize: 13,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            Text(value,
                style: TextStyle(
                    fontSize: 22, fontWeight: FontWeight.bold, color: color)),
          ]),
        ),
      ),
    );
  }

  Widget _topMedicamentosChart(double width) {
    final items = topMedicamentos.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = items.take(8).toList();
    if (top.isEmpty) return const SizedBox.shrink();

    final bars = List.generate(
        top.length,
        (i) => BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                  toY: top[i].value.toDouble(),
                  color: primaryColor,
                  width: 16,
                  borderRadius: BorderRadius.circular(4))
            ]));

    final maxY = top.map((e) => e.value).reduce(max).toDouble() * 1.2;

    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Medicamentos mais movimentados',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: primaryColor)),
          const SizedBox(height: 16),
          SizedBox(
            height: 250,
            child: BarChart(
              BarChartData(
                maxY: maxY,
                alignment: BarChartAlignment.spaceAround,
                barGroups: bars,
                gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: maxY / 5),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  show: true,
                  topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (v, meta) {
                          final idx = v.toInt();
                          if (idx < 0 || idx >= top.length)
                            return const SizedBox.shrink();
                          final name = top[idx].key.split(' ').first;
                          // CORREÇÃO FINAL: Passa 'meta' nomeado para o construtor (necessário no fl_chart 1.1.1)
                          return SideTitleWidget(
                            meta: meta,
                            angle: -0.8,
                            space: 10,
                            child: Text(name,
                                style: const TextStyle(
                                    fontSize: 9, fontWeight: FontWeight.w600)),
                          );
                        }),
                  ),
                  leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                          showTitles: true,
                          interval: maxY / 5,
                          getTitlesWidget: (value, meta) {
                            return Text(value.toInt().toString(),
                                style: const TextStyle(fontSize: 10));
                          })),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _movementsLine() {
    if (movimentosSerie.isEmpty) return const SizedBox.shrink();

    final spots = movimentosSerie
        .asMap()
        .entries
        .map((e) => FlSpot(e.key.toDouble(), e.value.value.toDouble()))
        .toList();

    final maxVal = spots.map((s) => s.y.abs()).reduce(max).toDouble() * 1.1;

    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
              'Movimentações por dia (${period.end.difference(period.start).inDays} dias)',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: primaryColor)),
          const SizedBox(height: 16),
          SizedBox(
            height: 250,
            child: LineChart(
              LineChartData(
                maxY: maxVal,
                minY: -maxVal,
                gridData: FlGridData(show: true, drawVerticalLine: false),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  show: true,
                  topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 30,
                        interval: (movimentosSerie.length / 5)
                            .floor()
                            .toDouble()
                            .clamp(1.0, double.infinity),
                        getTitlesWidget: (v, meta) {
                          final idx = v.toInt();
                          if (idx < 0 || idx >= movimentosSerie.length)
                            return const SizedBox.shrink();
                          final dt = movimentosSerie[idx].date;
                          return Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(DateFormat('dd/MM').format(dt),
                                  style: const TextStyle(fontSize: 9)));
                        }),
                  ),
                  leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 40,
                          interval: maxVal / 4,
                          getTitlesWidget: (value, meta) {
                            return Text(value.toInt().toString(),
                                style: const TextStyle(fontSize: 10));
                          })),
                ),
                lineBarsData: [
                  LineChartBarData(
                      spots: spots,
                      color: primaryColor,
                      barWidth: 3,
                      isCurved: true,
                      belowBarData: BarAreaData(
                          show: true, color: primaryColor.withOpacity(0.1)),
                      dotData: const FlDotData(show: false))
                ],
                extraLinesData: ExtraLinesData(horizontalLines: [
                  HorizontalLine(
                    y: 0,
                    color: Colors.grey.shade400,
                    strokeWidth: 1,
                    dashArray: [10, 5],
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _lowMedicinesList() {
    if (medsEmFalta.isEmpty) return const SizedBox.shrink();
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Medicamentos Críticos (Falta / Vencimento Próximo)',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: dangerColor)),
          const Divider(height: 20),
          Column(
            children: medsEmFalta.take(5).map((m) {
              final isZero = m.quantidade <= 0;
              final days = m.diasEstimados.isInfinite || m.diasEstimados < 0
                  ? 'N/A'
                  : m.diasEstimados.toStringAsFixed(1);
              final isCritical = m.diasEstimados > 0 && m.diasEstimados <= 7.0;

              final color = isZero
                  ? dangerColor
                  : (isCritical ? warningColor : successColor);

              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                    backgroundColor: color.withOpacity(0.2),
                    child: Icon(
                        isZero ? Iconsax.close_circle : Iconsax.warning_2,
                        color: color,
                        size: 20)),
                title: Text(m.nome,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                    'Qtde: ${m.quantidade} un. | Consumo: $days dias',
                    style: TextStyle(color: Colors.grey.shade600)),
                trailing: Text(
                  isZero ? 'ESGOTADO' : (isCritical ? 'CRÍTICO' : 'ATENÇÃO'),
                  style: TextStyle(
                      color: color, fontWeight: FontWeight.bold, fontSize: 12),
                ),
              );
            }).toList(),
          ),
        ]),
      ),
    );
  }

  Widget _deliveryIssues() {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Resumo de Entregas',
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: primaryColor)),
          const Divider(height: 20),
          _buildDeliveryMetric(Iconsax.truck_fast, 'Entregas Agendadas',
              entregasTotal.toString(), primaryColor),
          _buildDeliveryMetric(
              Iconsax.timer,
              'Atrasadas',
              entregasAtrasadas.toString(),
              entregasAtrasadas > 0 ? warningColor : successColor),
          _buildDeliveryMetric(
              Iconsax.danger,
              'Com Divergência',
              entregasComDivergencia.toString(),
              entregasComDivergencia > 0 ? dangerColor : successColor),
          _buildDeliveryMetric(Iconsax.barcode, 'Leituras de Scanner',
              leiturasTotal.toString(), primaryColor.withOpacity(0.8)),
        ]),
      ),
    );
  }

  Widget _buildDeliveryMetric(
      IconData icon, String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: color.withOpacity(0.1),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
          Text(value,
              style: TextStyle(
                  fontWeight: FontWeight.bold, color: color, fontSize: 16)),
        ],
      ),
    );
  }

  // ---------- BUILD ----------
  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard CUIDA'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            onPressed: () async => await _refreshAll(),
            icon: const Icon(Iconsax.refresh),
            tooltip: 'Atualizar Dados',
          )
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () async => await _refreshAll(),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Cabeçalho da Unidade
                      Container(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Text(
                            'Análise de Desempenho da Unidade: ${unidadeId != null ? 'ID $unidadeId' : 'Não Definido'}',
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: primaryColor)),
                      ),

                      // 1. LINHA DE KPIS (Scroll Horizontal)
                      _kpisRow(),
                      const SizedBox(height: 24),

                      // 2. GRÁFICOS E INSIGHTS (Ajuste Responsivo)
                      if (width > 900)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: _topMedicamentosChart(width)),
                            const SizedBox(width: 16),
                            Expanded(child: _movementsLine()),
                          ],
                        )
                      else
                        Column(
                          children: [
                            _topMedicamentosChart(width),
                            const SizedBox(height: 16),
                            _movementsLine(),
                          ],
                        ),

                      const SizedBox(height: 16),

                      // 3. ALERTAS E PROBLEMAS DE ENTREGA (Ajuste Responsivo)
                      if (width > 900)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: _lowMedicinesList()),
                            const SizedBox(width: 16),
                            Expanded(child: _deliveryIssues()),
                          ],
                        )
                      else
                        Column(
                          children: [
                            _lowMedicinesList(),
                            const SizedBox(height: 16),
                            _deliveryIssues(),
                          ],
                        ),

                      const SizedBox(height: 40),
                    ]),
              ),
            ),
    );
  }
}
