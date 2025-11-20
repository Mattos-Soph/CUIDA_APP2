import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:iconsax/iconsax.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:cuida_app/src/shared/widgets/scanner_screen.dart'; // Importa ScannerScreen

// --- Modelos de Dados ---

class MedicamentoItem {
  final int id;
  final String nome;
  final String gtin;
  final String concentracao;
  final String forma;
  final String fabricante;
  final String fotoUrl;

  MedicamentoItem({
    required this.id,
    required this.nome,
    required this.gtin,
    required this.concentracao,
    required this.forma,
    required this.fabricante,
    required this.fotoUrl,
  });
}

class LoteSaldo {
  final int idLote;
  final String lote;
  final DateTime? vencimento;
  int quantidade;

  LoteSaldo({
    required this.idLote,
    required this.lote,
    required this.vencimento,
    required this.quantidade,
  });
}

// --- Tela de Gerenciamento de Estoque ---

class StockManagementScreen extends StatefulWidget {
  const StockManagementScreen({super.key});

  @override
  State<StockManagementScreen> createState() => _StockManagementScreenState();
}

class _StockManagementScreenState extends State<StockManagementScreen> {
  final SupabaseClient _supabase = Supabase.instance.client;

  bool _loading = true;
  bool _submitting = false;
  int? _unidadeId;
  String? _unidadeNome;

  List<MedicamentoItem> _medicamentos = [];
  final Map<int, List<LoteSaldo>> _saldosPorMedicamento = {};

  final Color primaryColor = Colors.blue.shade700;
  final Color successColor = Colors.green.shade600;
  final Color lowStockColor = Colors.orange.shade700;

  @override
  void initState() {
    super.initState();
    _init();
  }

  // --- Funções de Lógica ---

  Future<void> _init() async {
    setState(() => _loading = true);
    try {
      await _resolveUnidadeFromUser();
      if (_unidadeId != null) {
        await _refreshAll();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao inicializar: $e')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resolveUnidadeFromUser() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return;

    try {
      final funcionarioRow = await _supabase
          .from('funcionario')
          .select('id_unidade, id_funcionario')
          .eq('funcionario_uid', uid)
          .maybeSingle();

      final unidadeIdFromFunc = funcionarioRow?['id_unidade'] as int?;

      if (unidadeIdFromFunc != null) {
        _unidadeId = unidadeIdFromFunc;
        final urow = await _supabase
            .from('unidade')
            .select('nome_unidade')
            .eq('id_unidade', unidadeIdFromFunc)
            .maybeSingle();
        _unidadeNome = urow?['nome_unidade']?.toString();
        return;
      }
    } catch (e) {
      print('Erro ao buscar unidade do funcionário: $e');
    }

    _unidadeId = null;
    _unidadeNome = null;
  }

  // MÉTODO: Navega para a tela de Scanner e atualiza ao retornar
  Future<void> _openScannerAndRefresh() async {
    if (_unidadeId == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Selecione uma unidade para escanear a entrada.'),
        backgroundColor: Colors.red,
      ));
      return;
    }

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScannerScreen(unidadeId: _unidadeId!),
      ),
    );

    // Se a leitura foi bem-sucedida e retornou, atualiza o estoque.
    if (result != null &&
        result is Map<String, dynamic> &&
        result.containsKey('success')) {
      await _refreshAll();
    }
  }

  Future<void> _refreshAll() async {
    setState(() => _loading = true);
    try {
      final idsComEstoque = await _loadSaldos();
      await _loadMedicamentos(idsComEstoque);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao carregar: $e')));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  // MODIFICADO: Recebe IDs para filtrar a busca
  Future<void> _loadMedicamentos(List<int> ids) async {
    if (ids.isEmpty) {
      _medicamentos = [];
      return;
    }

    final res = await _supabase
        .from('medicamento')
        .select(
            'id_medicamento,nome,gtin,concentracao,forma_de_uso,fabricante,foto_url')
        .filter('id_medicamento', 'in', ids);

    final rows = (res as List<dynamic>? ?? []);
    _medicamentos = rows
        .map((r) {
          final id = r['id_medicamento'] as int?;
          return MedicamentoItem(
            id: id ?? 0,
            nome: r['nome']?.toString() ?? '-',
            gtin: r['gtin']?.toString() ?? '',
            concentracao: r['concentracao']?.toString() ?? '',
            forma: r['forma_de_uso']?.toString() ?? '',
            fabricante: r['fabricante']?.toString() ?? '',
            fotoUrl: r['foto_url']?.toString() ?? '',
          );
        })
        .where((item) => item.id != 0)
        .toList();
  }

  // MODIFICADO: Retorna a lista de IDs de medicamentos que possuem saldo
  Future<List<int>> _loadSaldos() async {
    _saldosPorMedicamento.clear();

    // 1. Carrega todos os lotes para obter o mapeamento Lote -> Medicamento
    final lotesRes = await _supabase
        .from('lote')
        .select('id_lote,id_medicamento,lote,data_vencimento');
    final lotes =
        (lotesRes as List<dynamic>? ?? []).cast<Map<String, dynamic>>();

    final curUn = _unidadeId;

    // 2. Consulta ESTOQUE, buscando APENAS colunas que existem.
    final estoqueRows = curUn != null
        ? await _supabase
            .from('estoque')
            .select('id_estoque,id_unidade,id_lote,quantidade')
            .eq('id_unidade', curUn) // Filtro essencial
        : <dynamic>[];
    final estoque =
        (estoqueRows as List<dynamic>? ?? []).cast<Map<String, dynamic>>();

    // Mapeamento Lote ID -> Medicamento ID
    final Map<int, int> medIdByLoteId = {};
    for (final l in lotes) {
      final idLote = l['id_lote'] as int?;
      final idMed = l['id_medicamento'] as int?;
      if (idLote != null && idMed != null) {
        medIdByLoteId[idLote] = idMed;
      }
    }

    // 3. Agrega quantidades por Lote ID
    final Map<int, int> qtyByLote = {};
    for (final row in estoque) {
      final idLote = row['id_lote'] as int?;
      final q = (row['quantidade'] as num?)?.toInt() ?? 0;
      if (idLote != null) qtyByLote[idLote] = (qtyByLote[idLote] ?? 0) + q;
    }

    final Set<int> idsComSaldo = {};

    // 4. Cria Saldos por Medicamento
    for (final l in lotes) {
      final idLote = l['id_lote'] as int?;
      final idMed = medIdByLoteId[idLote]; // Obtém ID do medicamento pelo Lote

      if (idLote == null || idMed == null) continue;

      final loteStr = l['lote']?.toString() ?? '-';
      DateTime? venc;
      try {
        venc = l['data_vencimento'] == null
            ? null
            : DateTime.parse(l['data_vencimento'].toString());
      } catch (_) {
        venc = null;
      }

      final quantidade = qtyByLote[idLote] ?? 0;

      // Inclui apenas lotes com saldo > 0
      if (quantidade > 0) {
        idsComSaldo
            .add(idMed); // Adiciona ID do medicamento à lista de IDs ativos

        final ls = LoteSaldo(
            idLote: idLote,
            lote: loteStr,
            vencimento: venc,
            quantidade: quantidade);
        _saldosPorMedicamento.putIfAbsent(idMed, () => []).add(ls);
      }
    }

    return idsComSaldo.toList();
  }

  Future<void> _openMovementDialog(
      {required MedicamentoItem med,
      LoteSaldo? lote,
      required bool isEntrada}) async {
    final qtyCtrl = TextEditingController(text: '1');
    final loteCtrl = TextEditingController(text: lote?.lote ?? '');
    final validadeCtrl = TextEditingController(
        text: lote?.vencimento != null
            ? DateFormat('yyyy-MM-dd').format(lote!.vencimento!)
            : '');

    final bool loteLocked = lote != null && !isEntrada;

    await showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('${isEntrada ? 'Entrada' : 'Saída'} — ${med.nome}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (med.concentracao.isNotEmpty)
                  Text('${med.concentracao} (${med.forma})',
                      style: TextStyle(color: Colors.grey[600])),
                const SizedBox(height: 12),
                TextField(
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Quantidade',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Iconsax.calculator),
                    )),
                const SizedBox(height: 16),
                TextField(
                    controller: loteCtrl,
                    readOnly: loteLocked,
                    decoration: InputDecoration(
                        labelText: 'Lote',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Iconsax.tag),
                        filled: loteLocked)),
                const SizedBox(height: 16),
                TextField(
                    controller: validadeCtrl,
                    readOnly: loteLocked,
                    keyboardType: TextInputType.datetime,
                    decoration: InputDecoration(
                        labelText: 'Validade (yyyy-MM-dd)',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Iconsax.calendar),
                        filled: loteLocked)),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar',
                    style: TextStyle(color: Colors.red))),
            ElevatedButton(
                onPressed: () async {
                  final q = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                  final loteStr = loteCtrl.text.trim();
                  final validadeStr = validadeCtrl.text.trim();

                  if (q <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Quantidade inválida')));
                    return;
                  }

                  if (validadeStr.isNotEmpty &&
                      !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(validadeStr)) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text(
                            'Formato de validade incorreto. Use AAAA-MM-DD.'))); // CORRIGIDO: Ponto e vírgula removido
                    return;
                  }

                  Navigator.pop(ctx);
                  await _applyMovement(
                      med: med,
                      loteStr: loteStr,
                      validadeStr: validadeStr,
                      quantidade: q,
                      isEntrada: isEntrada,
                      loteSaldo: lote);
                },
                child: const Text('Confirmar'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: isEntrada ? successColor : primaryColor,
                  foregroundColor: Colors.white,
                ))
          ],
        );
      },
    );
  }

  Future<void> _applyMovement({
    required MedicamentoItem med,
    required String loteStr,
    required String validadeStr,
    required int quantidade,
    required bool isEntrada,
    LoteSaldo? loteSaldo,
  }) async {
    final curUn = _unidadeId;
    if (curUn == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Unidade não definida')));
      return;
    }

    setState(() => _submitting = true);
    final usuarioUid = _supabase.auth.currentUser?.id;

    try {
      final medId = med.id;
      int? idLote = loteSaldo?.idLote;
      int currentLoteQty = 0;

      // 1) Garantir/obter id_lote (Se não veio do chip)
      if (idLote == null && loteStr.isNotEmpty) {
        final exist = await _supabase
            .from('lote')
            .select('id_lote')
            .eq('id_medicamento', medId)
            .eq('lote', loteStr)
            .maybeSingle();

        if (exist != null) {
          idLote = exist['id_lote'] as int?;
        } else {
          // Inserir novo lote
          final insert = await _supabase
              .from('lote')
              .insert({
                'id_medicamento': medId,
                'lote': loteStr,
                if (validadeStr.isNotEmpty) 'data_vencimento': validadeStr,
              })
              .select()
              .maybeSingle();
          idLote = insert?['id_lote'] as int?;
        }
      }

      // VALIDAÇÃO CRÍTICA: O esquema exige id_lote NOT NULL.
      if (idLote == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text(
                  'ID do lote não encontrado ou criado. Movimentação cancelada.'),
              backgroundColor: Colors.red));
        }
        return;
      }

      // 2) Checar saldo atual do lote (naquela unidade)
      final existingEstoqueRow = await _supabase
          .from('estoque')
          .select('id_estoque, quantidade')
          .eq('id_unidade', curUn)
          .eq('id_lote', idLote)
          .limit(1)
          .maybeSingle();

      currentLoteQty =
          (existingEstoqueRow?['quantidade'] as num?)?.toInt() ?? 0;
      final existingEstoqueId = existingEstoqueRow?['id_estoque'] as int?;

      final tipo = isEntrada ? 'entrada' : 'saida';
      final delta = isEntrada ? quantidade : -quantidade;

      // 3) Impedir saída que gere saldo negativo
      if (!isEntrada && (currentLoteQty + delta) < 0) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content:
                  Text('Saldo insuficiente. Saldo atual: $currentLoteQty')));
        }
        return;
      }

      // 4) Atualizar/Inserir no estoque (Tabela ESTOQUE)
      if (existingEstoqueId != null) {
        // Atualiza registro existente
        final prev = (existingEstoqueRow!['quantidade'] as num?)?.toInt() ?? 0;
        final newQty = prev + delta;
        await _supabase
            .from('estoque')
            .update({'quantidade': newQty}).eq('id_estoque', existingEstoqueId);
      } else {
        // Insere novo registro
        await _supabase.from('estoque').insert({
          'id_unidade': curUn,
          'id_lote': idLote,
          'quantidade': delta,
        });
      }

      // 5) Registrar movimentacoes_estoque
      await _supabase.from('movimentacoes_estoque').insert({
        'unidade_id': curUn,
        'medicamento_id': medId,
        'gtin': med.gtin.isEmpty ? null : med.gtin,
        'lote': loteStr.isEmpty ? null : loteStr,
        'tipo': tipo,
        'quantidade_movimentada': quantidade,
        'quantidade_anterior': currentLoteQty,
        'quantidade_posterior': currentLoteQty + delta,
        'observacao': 'Movimentação manual via app',
        'usuario_uid': usuarioUid,
      });

      // 6) Registrar no historico_scan
      await _supabase.from('historico_scan').insert({
        'medicamento_id': medId,
        'gtin': med.gtin.isEmpty ? null : med.gtin,
        'nome': med.nome,
        'validade': validadeStr.isEmpty ? null : validadeStr,
        'lote': loteStr.isEmpty ? null : loteStr,
        'aprovado': true,
        'tipo_movimentacao': tipo,
        'quantidade': quantidade,
        'usuario_uid': usuarioUid,
        'unidade_id': curUn,
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Movimentação registrada: ${tipo.toUpperCase()} • $quantidade un.'),
            backgroundColor: successColor));
      }

      await _refreshAll(); // Atualiza a lista
      if (mounted) setState(() {});
    } on PostgrestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro de BD ao atualizar: ${e.message}')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao atualizar estoque: $e')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _selectUnidadeManual() async {
    final unidades =
        await _supabase.from('unidade').select('id_unidade,nome_unidade');
    final rows =
        (unidades as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    int? selected = _unidadeId;

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(builder: (ctx2, setStateDialog) {
          return AlertDialog(
            title: const Text('Selecione a unidade',
                style: TextStyle(fontWeight: FontWeight.bold)),
            content: SizedBox(
              width: double.maxFinite,
              child: rows.isEmpty
                  ? const Text('Nenhuma unidade disponível')
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: rows.length,
                      itemBuilder: (_, i) {
                        final r = rows[i];
                        final id = r['id_unidade'] as int;
                        final name = r['nome_unidade']?.toString() ?? 'Unidade';
                        return Card(
                          elevation: 1,
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          child: RadioListTile<int>(
                            title: Text(name),
                            value: id,
                            groupValue: selected,
                            onChanged: (v) =>
                                setStateDialog(() => selected = v),
                            controlAffinity: ListTileControlAffinity.trailing,
                          ),
                        );
                      },
                    ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx2),
                  child: const Text('Cancelar',
                      style: TextStyle(color: Colors.red))),
              ElevatedButton(
                onPressed: selected == null
                    ? null
                    : () async {
                        final sel = selected!;

                        _unidadeId = sel;
                        final urow = await _supabase
                            .from('unidade')
                            .select('nome_unidade')
                            .eq('id_unidade', sel)
                            .maybeSingle();
                        _unidadeNome = urow?['nome_unidade']?.toString();
                        Navigator.pop(ctx2);
                        await _refreshAll();
                      },
                child: const Text('Confirmar'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: primaryColor,
                    foregroundColor: Colors.white),
              ),
            ],
          );
        });
      },
    );
  }

  // --- BUILD WIDGETS ---

  Widget _buildLoteChip(LoteSaldo l) {
    // Usar o contexto para formatar a data
    final currentLocale = Localizations.localeOf(context).toString();

    final vencStr = l.vencimento != null
        ? DateFormat('dd/MM/yyyy', currentLocale).format(l.vencimento!)
        : 'Sem Venc.';
    final isExpired =
        l.vencimento != null && l.vencimento!.isBefore(DateTime.now());
    final isLow = l.quantidade < 10 && l.quantidade > 0;

    Color bgColor;
    if (l.quantidade <= 0) {
      bgColor = Colors.red.shade100;
    } else if (isExpired) {
      bgColor = Colors.red.shade200;
    } else if (isLow) {
      bgColor = lowStockColor.withOpacity(0.2);
    } else {
      bgColor = successColor.withOpacity(0.1);
    }

    final labelColor =
        l.quantidade <= 0 || isExpired ? Colors.red.shade900 : Colors.black87;
    final icon = isExpired
        ? Iconsax.clock
        : (l.quantidade <= 0 ? Iconsax.close_circle : Iconsax.tag);

    return GestureDetector(
      // Lógica para abrir diálogo de saída com o lote selecionado
      onTap: l.quantidade > 0
          ? () => _openMovementDialog(
              med: _medicamentos.firstWhere((m) =>
                  m.id ==
                  _saldosPorMedicamento.entries
                      .firstWhere((e) => e.value.contains(l))
                      .key),
              lote: l,
              isEntrada: false)
          : null,
      child: Chip(
        avatar: Icon(icon, size: 16, color: labelColor),
        label: Text('${l.lote} • ${l.quantidade} un. • $vencStr'),
        backgroundColor: bgColor,
        labelStyle: TextStyle(
            fontSize: 12, color: labelColor, fontWeight: FontWeight.w500),
        side: l.quantidade <= 0
            ? BorderSide(color: Colors.red.shade300, width: 1)
            : null,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Widget _buildMedicamentoCard(MedicamentoItem med, double width) {
    final lotes = _saldosPorMedicamento[med.id] ?? [];
    final lotesAtivos = lotes.where((l) => l.quantidade > 0).toList();
    final total = lotes.fold<int>(0, (p, e) => p + e.quantidade);
    final low = total < 10 && total > 0;
    final zero = total == 0;

    Color totalColor;
    if (zero) {
      totalColor = Colors.grey.shade500;
    } else if (low) {
      totalColor = lowStockColor;
    } else {
      totalColor = successColor;
    }

    return Card(
      elevation: 4,
      margin:
          EdgeInsets.symmetric(vertical: 8, horizontal: width > 700 ? 12 : 6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. HEADER (INFO + SALDO TOTAL)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Avatar/Ícone
              CircleAvatar(
                  radius: 24,
                  backgroundColor: primaryColor.withOpacity(0.1),
                  child: const Icon(Iconsax.box, color: Colors.blue)),
              const SizedBox(width: 12),

              // Nome e Detalhes
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(med.nome,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w700)),
                      Text('${med.concentracao} • ${med.forma}',
                          style:
                              TextStyle(color: Colors.grey[700], fontSize: 13)),
                      if (med.fabricante.isNotEmpty)
                        Text('Fab: ${med.fabricante}',
                            style: TextStyle(
                                color: Colors.grey[600], fontSize: 12)),
                    ]),
              ),

              // Saldo Total
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(total.toString(),
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 24,
                        color: totalColor)),
                const Text('un. total',
                    style: TextStyle(fontSize: 12, color: Colors.black54)),
              ]),
            ]),

            const Divider(height: 24),

            // 2. CHIPS DE LOTE E AVISOS
            if (zero)
              Text('ESTOQUE ESGOTADO.',
                  style: TextStyle(
                      color: Colors.red.shade700, fontWeight: FontWeight.w600)),
            if (low && !zero)
              Text('ESTOQUE BAIXO (Abaixo de 10 un.)',
                  style: TextStyle(
                      color: lowStockColor, fontWeight: FontWeight.w600)),

            if (lotesAtivos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: lotesAtivos.map(_buildLoteChip).toList(),
                ),
              ),

            const SizedBox(height: 20),

            // 3. BOTÕES DE MOVIMENTAÇÃO (REMOVIDOS DE DENTRO DO CARD)
            // Lembre-se: Movimentação é feita pelo Scanner ou pelo FloatingActionButton
          ],
        ),
      ),
    );
  }

  // --- WIDGET PRINCIPAL ---

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;

    // Captura o locale atual do contexto para formatação do cabeçalho
    final currentLocale = Localizations.localeOf(context).toString();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Gestão de Estoque'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        actions: [
          // Botão Escanear/Leitura
          IconButton(
            onPressed: _unidadeId == null
                ? _selectUnidadeManual
                : _openScannerAndRefresh,
            icon: Icon(Iconsax.scan_barcode),
            tooltip: 'Escanear Entrada',
          ),
          if (_unidadeId != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(6)),
                  child: Text(
                    _unidadeNome ?? 'Unidade $_unidadeId',
                    style: const TextStyle(
                        fontWeight: FontWeight.w500, fontSize: 13),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (_unidadeId == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Iconsax.building,
                          size: 72, color: primaryColor.withOpacity(0.5)),
                      const SizedBox(height: 16),
                      const Text('Unidade não definida',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      const Text(
                          'Seu usuário ainda não está vinculado a uma unidade. Selecione uma unidade para gerenciar o estoque localmente.',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 24),
                      ElevatedButton.icon(
                          onPressed: _selectUnidadeManual,
                          icon: const Icon(Iconsax.building),
                          label: const Text('Selecionar Unidade'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: primaryColor,
                              foregroundColor: Colors.white)),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                          onPressed: _resolveUnidadeFromUser,
                          icon: const Icon(Iconsax.refresh),
                          label: const Text('Tentar Vínculo Automático')),
                    ]),
                  ),
                )
              : Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  child: LayoutBuilder(builder: (context, constraints) {
                    if (_medicamentos.isEmpty) {
                      return Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Iconsax.box_search,
                                size: 72, color: Colors.grey.shade400),
                            const SizedBox(height: 12),
                            const Text(
                                'Nenhum medicamento encontrado em estoque ativo.',
                                style: TextStyle(
                                    fontSize: 16, color: Colors.black54)),
                            const SizedBox(height: 16),
                            ElevatedButton.icon(
                              onPressed: _refreshAll,
                              icon: const Icon(Iconsax.refresh),
                              label: const Text('Recarregar'),
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: primaryColor,
                                  foregroundColor: Colors.white),
                            )
                          ],
                        ),
                      );
                    }

                    if (width > 900) {
                      return GridView.builder(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          childAspectRatio: 3 / 2.5,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                        ),
                        itemCount: _medicamentos.length,
                        itemBuilder: (ctx, i) =>
                            _buildMedicamentoCard(_medicamentos[i], width),
                      );
                    } else if (width > 600) {
                      return GridView.builder(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          childAspectRatio: 3 / 2.5,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                        ),
                        itemCount: _medicamentos.length,
                        itemBuilder: (ctx, i) =>
                            _buildMedicamentoCard(_medicamentos[i], width),
                      );
                    } else {
                      return ListView.builder(
                        itemCount: _medicamentos.length,
                        itemBuilder: (ctx, i) {
                          final m = _medicamentos[i];
                          return _buildMedicamentoCard(m, width);
                        },
                      );
                    }
                  }),
                )),
      floatingActionButton: FloatingActionButton(
        onPressed: _submitting ? null : _refreshAll,
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        child: _submitting
            ? const CircularProgressIndicator(color: Colors.white)
            : const Icon(Iconsax.refresh),
        tooltip: 'Atualizar Estoque',
      ),
    );
  }
}
