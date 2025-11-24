import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:flutter/widgets.dart';

class ScannerScreen extends StatefulWidget {
  final int unidadeId;

  const ScannerScreen({super.key, required this.unidadeId});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  final SupabaseClient supabase = Supabase.instance.client;

  // Variáveis para dados capturados do Supabase
  int? _medicamentoId;
  String _gtin = '';
  String _nomeMedicamento = '';
  final TextEditingController _quantityController =
      TextEditingController(text: '1');

  // Variáveis para dados manuais (Lote e Validade)
  final TextEditingController _loteController = TextEditingController();
  final TextEditingController _validadeController = TextEditingController();

  bool _isSaving = false;
  bool _isScanningLocked = false;
  bool _dataFound = false;

  // Variável de estado para o tipo de movimentação
  String _movementType = 'entrada'; // 'entrada' ou 'saida'

  final Color primaryColor = Colors.blue.shade700;
  final Color successColor = Colors.green.shade600;
  final Color dangerColor = Colors.red.shade600;

  @override
  void dispose() {
    _loteController.dispose();
    _validadeController.dispose();
    _quantityController.dispose();
    super.dispose();
  }

  // NOVO MÉTODO: Abre o seletor de data e formata para o banco (YYYY-MM-DD)
  Future<void> _selectDate() async {
    DateTime? picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now().add(const Duration(days: 30)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365 * 10)),
      locale: const Locale('pt', 'BR'),
    );

    if (picked != null) {
      final sqlDate = DateFormat('yyyy-MM-dd').format(picked);

      setState(() {
        _validadeController.text = sqlDate;
      });
    }
  }

  // --- Lógica de Busca e Preenchimento Automático ---

  Future<void> _searchAndFillData(String gtin) async {
    FocusScope.of(context).unfocus();

    setState(() {
      _gtin = gtin;
      _medicamentoId = null;
      _nomeMedicamento = 'Buscando...';
      _dataFound = false;
    });

    try {
      final res = await supabase
          .from('medicamento')
          .select(
              'id_medicamento,nome,gtin,concentracao,forma_de_uso,fabricante')
          .eq('gtin', gtin)
          .maybeSingle();

      if (res != null) {
        setState(() {
          _medicamentoId = res['id_medicamento'] as int?;
          _nomeMedicamento =
              res['nome']?.toString() ?? 'Medicamento Desconhecido';
          _dataFound = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Medicamento encontrado: $_nomeMedicamento'),
          backgroundColor: successColor,
          duration: const Duration(seconds: 2),
        ));
        return;
      }

      setState(() {
        _nomeMedicamento = 'Não encontrado. Edite o nome.';
        _dataFound = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('GTIN não encontrado. Preencha manualmente.'),
          duration: Duration(seconds: 3)));
    } catch (e) {
      print('ERRO na busca por GTIN: $e');
      setState(() {
        _nomeMedicamento = 'Erro na busca.';
        _dataFound = false;
      });
    } finally {
      _isScanningLocked = false;
    }
  }

  // --- Lógica de Salvar no Estoque (Entrada/Saída) ---

  Future<void> _saveScanAndStockEntry() async {
    if (!_dataFound) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Por favor, escaneie um item ou preencha o nome do medicamento.'),
          backgroundColor: Colors.red));
      return;
    }

    final nome = _nomeMedicamento.trim();
    final lote = _loteController.text.trim();
    final validade = _validadeController.text.trim();
    final quantity = int.tryParse(_quantityController.text.trim()) ?? 0;

    final usuarioUid = supabase.auth.currentUser?.id;
    final unidadeId = widget.unidadeId;
    final isEntrada = _movementType == 'entrada';

    if (lote.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('O campo Lote é obrigatório para rastreamento.'),
          backgroundColor: Colors.red));
      return;
    }
    if (quantity <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('A quantidade deve ser maior que zero.'),
          backgroundColor: Colors.red));
      return;
    }
    if (validade.isEmpty && isEntrada) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('A validade é obrigatória para novas entradas.'),
          backgroundColor: Colors.red));
      return;
    }
    if (validade.isNotEmpty &&
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(validade)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Formato de validade incorreto. Use AAAA-MM-DD.'),
          backgroundColor: Colors.red));
      return;
    }

    setState(() => _isSaving = true);

    try {
      final medId = _medicamentoId;
      if (medId == null) {
        throw Exception("ID do medicamento não resolvido.");
      }

      // 1. Atualizar GTIN em 'medicamento' se estiver faltando
      if (_gtin.isNotEmpty) {
        try {
          await supabase
              .from('medicamento')
              .update({'gtin': _gtin}).eq('id_medicamento', medId);
        } catch (_) {}
      }

      // 2. Garantir/descobrir id_lote (Obrigatório)
      int? idLote;
      final existL = await supabase
          .from('lote')
          .select('id_lote, data_vencimento')
          .eq('id_medicamento', medId)
          .eq('lote', lote)
          .maybeSingle();

      if (existL != null) {
        idLote = existL['id_lote'] as int?;
        // Se for SAÍDA, a validade não é atualizada, mas é importante para o BD
        // Se for ENTRADA e a validade for diferente, cria-se um novo lote (mas não faremos isso aqui para simplificar a lógica)
      } else {
        // Criar novo lote (só permitido se for ENTRADA, para SAÍDA deve-se usar lote existente)
        if (!isEntrada) {
          throw Exception(
              "Lote não encontrado. Para SAÍDA, use um lote existente.");
        }
        final insertL = await supabase
            .from('lote')
            .insert({
              'id_medicamento': medId,
              'lote': lote,
              'data_vencimento': validade, // Deve ser preenchida aqui
            })
            .select('id_lote')
            .maybeSingle();
        idLote = insertL?['id_lote'] as int?;
      }

      if (idLote == null) {
        throw Exception("Falha ao criar/encontrar Lote no banco.");
      }

      // 3. Checar saldo atual para validação de SAÍDA
      var queryEstoque = supabase
          .from('estoque')
          .select('id_estoque, quantidade')
          .eq('id_unidade', unidadeId)
          .eq('id_lote', idLote);

      final existingEstoqueRow = await queryEstoque.limit(1).maybeSingle();

      final currentEstoqueQty =
          (existingEstoqueRow?['quantidade'] as num?)?.toInt() ?? 0;
      final existingEstoqueId = existingEstoqueRow?['id_estoque'] as int?;

      final delta = isEntrada ? quantity : -quantity;
      final newQty = currentEstoqueQty + delta;

      // Validação de Saldo (apenas para SAÍDA)
      if (!isEntrada && newQty < 0) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('Saldo insuficiente. Saldo atual: $currentEstoqueQty'),
            backgroundColor: dangerColor));
        return;
      }

      // 4. Inserir/Atualizar estoque (Tabela ESTOQUE)
      if (existingEstoqueId != null) {
        // Atualiza registro existente
        await supabase
            .from('estoque')
            .update({'quantidade': newQty}).eq('id_estoque', existingEstoqueId);
      } else {
        // Insere novo registro (só permitido se for ENTRADA)
        if (!isEntrada) {
          throw Exception(
              "Impossível dar saída: Item não encontrado em estoque.");
        }
        final insertPayload = {
          'id_unidade': unidadeId,
          'quantidade': quantity,
          'id_lote': idLote,
        };
        await supabase.from('estoque').insert(insertPayload);
      }

      // 5. Registrar movimentacoes_estoque (sem a coluna 'lote' string)
      await supabase.from('movimentacoes_estoque').insert({
        'unidade_id': unidadeId,
        'medicamento_id': medId,
        'gtin': _gtin.isEmpty ? null : _gtin,
        // REMOVIDO: 'lote': lote.isEmpty ? null : lote, <--- SOLUÇÃO FINAL DE BD
        'tipo': _movementType,
        'quantidade_movimentada': quantity,
        'quantidade_anterior': currentEstoqueQty,
        'quantidade_posterior': newQty,
        'observacao':
            'Movimentação via scanner (${isEntrada ? 'Entrada' : 'Saída'})',
        'usuario_uid': usuarioUid,
      });

      // 6. Registrar no historico_scan (sem a coluna 'lote' string)
      await supabase.from('historico_scan').insert({
        'medicamento_id': medId,
        'gtin': _gtin.isEmpty ? null : _gtin,
        'nome': nome,
        'validade': validade.isEmpty ? null : validade,
        // REMOVIDO: 'lote': lote.isEmpty ? null : lote, <--- SOLUÇÃO FINAL DE BD
        'aprovado': true,
        'tipo_movimentacao': _movementType,
        'quantidade': quantity,
        'usuario_uid': usuarioUid,
        'unidade_id': unidadeId,
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                '✅ ${_movementType.toUpperCase()} registrada com sucesso!'),
            backgroundColor: isEntrada ? successColor : primaryColor));
        Navigator.of(context).pop({'success': true});
      }
    } on PostgrestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Erro de BD: ${e.message}'),
            backgroundColor: dangerColor));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Erro ao salvar: ${e.toString()}'),
            backgroundColor: dangerColor));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Widget _buildScannerView(double height) {
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: primaryColor.withOpacity(0.5), width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          MobileScanner(
            controller: MobileScannerController(
              detectionSpeed: DetectionSpeed.normal,
              detectionTimeoutMs: 1500,
            ),
            onDetect: (capture) {
              if (_isScanningLocked || _dataFound) return;
              final barcodes = capture.barcodes;
              if (barcodes.isEmpty) return;
              final code = barcodes.first.rawValue;
              if (code != null && code.isNotEmpty) {
                _isScanningLocked = true;
                _searchAndFillData(code);
              }
            },
          ),
          // Overlay para feedback visual
          Center(
            child: Container(
              width: height * 0.7,
              height: height * 0.4,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 2),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          ),
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Iconsax.barcode, color: Colors.white, size: 40),
                SizedBox(height: 8),
                Text(
                  _dataFound
                      ? 'Leitura Concluída'
                      : (_isScanningLocked
                          ? 'Buscando Item...'
                          : 'Aponte o Código de Barras'),
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmationView() {
    String displayValidade = _validadeController.text;
    if (displayValidade.isNotEmpty &&
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(displayValidade)) {
      try {
        final date = DateTime.parse(displayValidade);
        displayValidade = DateFormat('dd/MM/yyyy').format(date);
      } catch (_) {
        // Se falhar o parse, mantém o formato SQL
      }
    }

    final displayValidadeController =
        TextEditingController(text: displayValidade);
    final isEntrada = _movementType == 'entrada';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // DADOS DO MEDICAMENTO (READ ONLY)
        Card(
          elevation: 4,
          margin: EdgeInsets.zero,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Iconsax.box, color: primaryColor),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(_nomeMedicamento,
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: primaryColor)),
                    ),
                  ],
                ),
                Divider(),
                Text('GTIN Capturado: $_gtin',
                    style: TextStyle(fontSize: 13, color: Colors.grey[700])),
              ],
            ),
          ),
        ),

        SizedBox(height: 24),

        // SELEÇÃO DE TIPO DE MOVIMENTAÇÃO
        Center(
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                  value: 'entrada',
                  label: Text('Entrada'),
                  icon: Icon(Iconsax.add_circle)),
              ButtonSegment(
                  value: 'saida',
                  label: Text('Saída'),
                  icon: Icon(Iconsax.minus)),
            ],
            selected: <String>{_movementType},
            onSelectionChanged: (Set<String> newSelection) {
              setState(() {
                _movementType = newSelection.first;
              });
            },
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: isEntrada ? successColor : dangerColor,
              selectedForegroundColor: Colors.white,
              // Mantém as cores nos botões não selecionados
              foregroundColor: isEntrada ? successColor : dangerColor,
            ),
          ),
        ),

        SizedBox(height: 24),
        Text('Dados de Rastreamento (Lote/Validade/Qtd)',
            style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.black87)),
        Divider(),

        // CAMPO DE LOTE
        TextField(
          controller: _loteController,
          decoration: const InputDecoration(
            labelText: 'Lote (Obrigatório)',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Iconsax.tag),
          ),
        ),
        SizedBox(height: 16),

        // CAMPO DE VALIDADE COM DATE PICKER
        GestureDetector(
          onTap: isEntrada
              ? _selectDate
              : null, // Apenas permite seleção se for ENTRADA
          child: AbsorbPointer(
            child: TextField(
              controller: displayValidadeController,
              readOnly: !isEntrada, // Bloqueia edição manual em Saída
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                labelText: 'Validade ${isEntrada ? '*' : ''}',
                hintText: isEntrada ? 'Selecione a data' : 'Lote existente',
                border: const OutlineInputBorder(),
                prefixIcon: Icon(Iconsax.calendar),
                suffixIcon: isEntrada
                    ? Icon(Iconsax.arrow_down_1, color: primaryColor, size: 16)
                    : null,
              ),
            ),
          ),
        ),

        SizedBox(height: 16),
        TextField(
          controller: _quantityController,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Quantidade para ${_movementType.toUpperCase()}',
            border: const OutlineInputBorder(),
            prefixIcon: Icon(Iconsax.calculator),
          ),
        ),

        SizedBox(height: 32),

        // BOTÃO DE CONFIRMAÇÃO
        ElevatedButton.icon(
          onPressed: _isSaving ? null : _saveScanAndStockEntry,
          icon: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      color: Colors.white, strokeWidth: 2))
              : Icon(isEntrada ? Iconsax.arrow_up_3 : Iconsax.arrow_down_2),
          label: Text(_isSaving
              ? 'Salvando...'
              : 'Confirmar ${_movementType.toUpperCase()}'),
          style: ElevatedButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            backgroundColor: isEntrada ? successColor : dangerColor,
            foregroundColor: Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            elevation: 5,
          ),
        ),

        SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _isSaving
              ? null
              : () => setState(() {
                    _dataFound = false; // Volta para o modo scanner
                    _loteController.clear();
                    _validadeController.clear();
                    _isScanningLocked = false;
                    _movementType = 'entrada'; // Reseta o tipo de movimento
                  }),
          icon: Icon(Iconsax.scan),
          label: Text('Escanear Outro Item'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(50),
            foregroundColor: primaryColor,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final scannerHeight = screenHeight * 0.4;

    return Scaffold(
      appBar: AppBar(
        title: Text(_dataFound ? 'Confirmar Movimentação' : 'Escanear Item'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_dataFound)
              // 1. ÁREA DO SCANNER (visível no modo de busca)
              _buildScannerView(scannerHeight),

            if (!_dataFound) SizedBox(height: 16),

            // 2. VIEW DE CONFIRMAÇÃO (visível após a leitura)
            if (_dataFound)
              _buildConfirmationView()
            else if (!_isScanningLocked)
              // Mensagem para o usuário na tela de scan
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Text(
                    'Escaneie o código de barras para iniciar a entrada no estoque da unidade ID: ${widget.unidadeId}',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
          ],
        ),
      ),
    );
  }
}
