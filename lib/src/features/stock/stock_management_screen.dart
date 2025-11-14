import 'package:flutter/material.dart';
import 'package:cuida_app/src/core/theme/app_colors.dart';
import 'package:cuida_app/src/shared/widgets/scanner_screen.dart';
import 'package:intl/intl.dart';
import 'package:iconsax/iconsax.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class Medicamento {
  final int? id;
  final String gtin;
  final String nome;
  final String dosagem;
  final String forma;
  final String fabricante;
  final String validade;
  final String lote;
  int quantidade; // calculado a partir das movimentações

  Medicamento({
    this.id,
    required this.gtin,
    required this.nome,
    required this.dosagem,
    required this.forma,
    required this.fabricante,
    required this.validade,
    required this.lote,
    required this.quantidade,
  });
}

class Movement {
  final DateTime timestamp;
  final String tipo; // 'entrada' | 'saida'
  final int quantidade;
  final String nome;
  final String? gtin;
  final String? lote;
  final String? validade;
  final int? medicamentoId;
  final Map<String, dynamic>? rawRow;

  Movement({
    required this.timestamp,
    required this.tipo,
    required this.quantidade,
    required this.nome,
    this.gtin,
    this.lote,
    this.validade,
    this.medicamentoId,
    this.rawRow,
  });
}

class StockManagementScreen extends StatefulWidget {
  const StockManagementScreen({super.key});
  @override
  State<StockManagementScreen> createState() => _StockManagementScreenState();
}

class _StockManagementScreenState extends State<StockManagementScreen> {
  final SupabaseClient _supabase = Supabase.instance.client;

  final List<Medicamento> _medicamentos = [];
  final List<Movement> _movimentacoes = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadAll(); // carrega meds e histórico
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    try {
      await Future.wait([_loadMedicamentos(), _loadHistory()]);
      // após carregar ambos, calcula os saldos
      _calcularSaldos();
    } catch (e) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Erro ao carregar dados: $e')));
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadMedicamentos() async {
    try {
      final res = await _supabase.from('medicamentos').select(
              'id, gtin, nome, dosagem, forma, fabricante, validade, lote')
          as List<dynamic>;
      final rows = res.cast<Map<String, dynamic>>();
      _medicamentos.clear();
      for (final r in rows) {
        _medicamentos.add(Medicamento(
          id: r['id'] is int
              ? r['id'] as int
              : int.tryParse(r['id']?.toString() ?? '') ?? null,
          gtin: r['gtin']?.toString() ?? '',
          nome: r['nome']?.toString() ?? '',
          dosagem: r['dosagem']?.toString() ?? '',
          forma: r['forma']?.toString() ?? '',
          fabricante: r['fabricante']?.toString() ?? '',
          validade: r['validade']?.toString() ?? '',
          lote: r['lote']?.toString() ?? '',
          quantidade: 0, // inicialmente 0, será calculado
        ));
      }
    } catch (e) {
      throw 'Erro ao carregar medicamentos: $e';
    }
  }

  Future<void> _loadHistory() async {
    try {
      // Carregar scan_history; ajustar limite se precisar de mais histórico
      final res = await _supabase
          .from('scan_history')
          .select(
              'id, medicamento_id, gtin, nome, lote, validade, quantity, movement_type, created_at')
          .order('created_at', ascending: false)
          .limit(1000) as List<dynamic>;
      final rows = res.cast<Map<String, dynamic>>();
      _movimentacoes.clear();
      for (final r in rows) {
        DateTime ts;
        try {
          ts = r['created_at'] == null
              ? DateTime.now()
              : DateTime.parse(r['created_at'].toString());
        } catch (_) {
          ts = DateTime.now();
        }
        final tipo = (r['movement_type']?.toString() ?? 'entrada');
        final qty = (r['quantity'] is int)
            ? r['quantity'] as int
            : int.tryParse(r['quantity']?.toString() ?? '') ?? 0;
        _movimentacoes.add(Movement(
          timestamp: ts,
          tipo: tipo,
          quantidade: qty,
          nome: r['nome']?.toString() ?? 'Desconhecido',
          gtin: r['gtin']?.toString(),
          lote: r['lote']?.toString(),
          validade: r['validade']?.toString(),
          medicamentoId: r['medicamento_id'] is int
              ? r['medicamento_id'] as int
              : int.tryParse(r['medicamento_id']?.toString() ?? '') ?? null,
          rawRow: r,
        ));
      }
    } catch (e) {
      throw 'Erro ao carregar histórico: $e';
    }
  }

  void _calcularSaldos() {
    // Mapa por medicamento_id -> saldo
    final Map<int, int> saldoPorId = {};
    // Mapa por gtin -> saldo (para movimentações sem medicamento_id)
    final Map<String, int> saldoPorGtin = {};

    for (final mv in _movimentacoes) {
      final sign = mv.tipo == 'entrada' ? 1 : -1;
      final delta = sign * mv.quantidade;
      if (mv.medicamentoId != null) {
        saldoPorId[mv.medicamentoId!] =
            (saldoPorId[mv.medicamentoId!] ?? 0) + delta;
      } else if (mv.gtin != null && mv.gtin!.isNotEmpty) {
        saldoPorGtin[mv.gtin!] = (saldoPorGtin[mv.gtin!] ?? 0) + delta;
      }
    }

    // Atualiza _medicamentos.quantidade usando medicamento_id ou gtin; se não houver movimento, fica 0
    for (final med in _medicamentos) {
      int q = 0;
      if (med.id != null && saldoPorId.containsKey(med.id)) {
        q = saldoPorId[med.id!]!;
      } else if (med.gtin.isNotEmpty && saldoPorGtin.containsKey(med.gtin)) {
        q = saldoPorGtin[med.gtin]!;
      } else {
        q = 0;
      }
      med.quantidade = q;
    }

    // Se existir movimentações vinculadas a GTINs que não estão na tabela medicamentos,
    // opcionalmente podemos adicionar entradas "fantasma" ao estoque. Aqui deixo como comentário:
    // saldoPorGtin.forEach((gtin, q) {
    //   if (!_medicamentos.any((m) => m.gtin == gtin)) {
    //     _medicamentos.add(Medicamento(id: null, gtin: gtin, nome: 'Desconhecido', dosagem: '', forma: '', fabricante: '', validade: '', lote: '', quantidade: q));
    //   }
    // });

    setState(() {});
  }

  Future<void> _abrirScanner() async {
    final result = await Navigator.push<Map<String, dynamic>?>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerScreen()),
    );

    if (result != null) {
      // comportamento imediato: adicionar ao topo do histórico e recalcular
      final quantity = (result['quantity'] is int)
          ? result['quantity'] as int
          : int.tryParse(result['quantity']?.toString() ?? '') ?? 0;
      final movementType = result['movement_type']?.toString() ?? 'entrada';
      final nome = result['nome']?.toString() ?? 'Desconhecido';
      final gtin = result['gtin']?.toString();
      final lote = result['lote']?.toString();
      final validade = result['validade']?.toString();
      final medicamentoId = (result['id'] is int)
          ? result['id'] as int
          : (int.tryParse(result['id']?.toString() ?? '') ?? null);

      final mov = Movement(
        timestamp: DateTime.now(),
        tipo: movementType,
        quantidade: quantity,
        nome: nome,
        gtin: gtin,
        lote: lote,
        validade: validade,
        medicamentoId: medicamentoId,
        rawRow: result['scan_history_row'] as Map<String, dynamic>?,
      );

      setState(() {
        _movimentacoes.insert(0, mov);
      });

      // recalcula saldos locais imediatamente
      _calcularSaldos();

      // sincroniza com backend (recarrega histórico/medicamentos)
      await _loadAll();
    }
  }

  Widget _buildMedicamentosList(double width) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_medicamentos.isEmpty) {
      return const Center(child: Text('Nenhum medicamento encontrado'));
    }
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.separated(
        itemCount: _medicamentos.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, i) {
          final m = _medicamentos[i];
          return ListTile(
            contentPadding:
                EdgeInsets.symmetric(horizontal: width * 0.04, vertical: 8),
            leading: CircleAvatar(
                backgroundColor: Colors.blue.shade50,
                child: const Icon(Iconsax.box)),
            title: Text(m.nome,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(
                'GTIN: ${m.gtin}\nLote: ${m.lote} • Val: ${m.validade}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
            trailing: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${m.quantidade}',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 6),
              Text('un.',
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
            ]),
            isThreeLine: true,
            onTap: () {
              // opcional: mostrar histórico específico do medicamento
              _showMedicamentoDetails(m);
            },
          );
        },
      ),
    );
  }

  void _showMedicamentoDetails(Medicamento m) {
    final related = _movimentacoes
        .where((mv) =>
            mv.medicamentoId == m.id || (mv.gtin != null && mv.gtin == m.gtin))
        .toList();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(m.nome),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: related.length,
            itemBuilder: (_, i) {
              final mv = related[i];
              final time = DateFormat('dd/MM/yyyy HH:mm').format(mv.timestamp);
              return ListTile(
                leading: Icon(
                    mv.tipo == 'entrada'
                        ? Icons.arrow_downward
                        : Icons.arrow_upward,
                    color: mv.tipo == 'entrada' ? Colors.green : Colors.red),
                title: Text('${mv.quantidade} • ${mv.tipo.toUpperCase()}'),
                subtitle: Text('Lote: ${mv.lote ?? '-'} • $time'),
              );
            },
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Fechar'))
        ],
      ),
    );
  }

  Widget _buildMovementsList(double width) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_movimentacoes.isEmpty)
      return Center(
          child: Text('Nenhuma movimentação registrada',
              style: TextStyle(color: Colors.grey.shade600)));
    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView.builder(
        itemCount: _movimentacoes.length,
        itemBuilder: (context, i) {
          final mv = _movimentacoes[i];
          final time = DateFormat('dd/MM/yyyy HH:mm').format(mv.timestamp);
          final color = mv.tipo == 'entrada'
              ? Colors.green.shade700
              : AppColors.laranjaSuave;
          return Card(
            margin: EdgeInsets.symmetric(horizontal: width * 0.04, vertical: 6),
            child: ListTile(
              leading: CircleAvatar(
                  backgroundColor: color.withOpacity(0.15),
                  child: Icon(
                      mv.tipo == 'entrada'
                          ? Icons.arrow_downward
                          : Icons.arrow_upward,
                      color: color)),
              title: Text('${mv.quantidade} x ${mv.nome}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                  'Lote: ${mv.lote ?? '-'} • Val: ${mv.validade ?? '-'}\nGTIN: ${mv.gtin ?? '-'}'),
              isThreeLine: true,
              trailing: Text(time, style: const TextStyle(fontSize: 12)),
              onTap: () {
                showDialog(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: Text(
                        '${mv.tipo.toUpperCase()} — ${mv.quantidade}x ${mv.nome}'),
                    content: Text(
                        'GTIN: ${mv.gtin ?? '-'}\nLote: ${mv.lote ?? '-'}\nValidade: ${mv.validade ?? '-'}\nData: $time'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Fechar'))
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Gestão de Estoque'),
        actions: [
          IconButton(onPressed: _abrirScanner, icon: const Icon(Iconsax.scan))
        ],
      ),
      body: LayoutBuilder(builder: (context, constraints) {
        final width = constraints.maxWidth;
        final isWide = width > 900;
        if (isWide) {
          return Row(children: [
            Expanded(
                flex: 2,
                child: Column(children: [
                  Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Text('Estoque',
                          style: Theme.of(context).textTheme.titleLarge)),
                  Expanded(child: _buildMedicamentosList(width))
                ])),
            VerticalDivider(width: 1),
            Expanded(
                flex: 3,
                child: Column(children: [
                  Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Text('Histórico de Movimentações',
                          style: Theme.of(context).textTheme.titleLarge)),
                  Expanded(child: _buildMovementsList(width))
                ])),
          ]);
        }

        return DefaultTabController(
          length: 2,
          child: Column(children: [
            Material(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: TabBar(
                  indicatorColor: Theme.of(context).primaryColor,
                  labelColor: Theme.of(context).primaryColor,
                  unselectedLabelColor: Colors.grey,
                  tabs: const [
                    Tab(text: 'Estoque', icon: Icon(Icons.inventory_2)),
                    Tab(text: 'Histórico', icon: Icon(Icons.history))
                  ]),
            ),
            Expanded(
                child: TabBarView(children: [
              _buildMedicamentosList(width),
              _buildMovementsList(width)
            ])),
          ]),
        );
      }),
      floatingActionButton: FloatingActionButton(
          onPressed: _abrirScanner, child: const Icon(Iconsax.scan)),
    );
  }
}
