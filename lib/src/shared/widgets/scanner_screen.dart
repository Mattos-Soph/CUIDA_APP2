import 'dart:async';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

class ScannerScreen extends StatefulWidget {
  final void Function(Map<String, dynamic>)? onScanned;
  const ScannerScreen({super.key, this.onScanned});
  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  bool _isScanning = true;
  String? _erro;
  Map<String, dynamic>? _medicamento;
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    print('ScannerScreen initialized');
  }

  void _debounce(VoidCallback action,
      {Duration duration = const Duration(milliseconds: 300)}) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(duration, action);
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  Map<String, String> parseGS1(String raw) {
    final s = raw.trim();
    final gs1Regex = RegExp(r'\(01\)(\d{13,14})\(17\)(\d{6})\(10\)([^\(]+)');
    final match = gs1Regex.firstMatch(s);
    if (match != null) {
      return {
        'gtin': match.group(1) ?? '',
        'validade': match.group(2) ?? '',
        'lote': match.group(3) ?? '',
      };
    }
    final onlyDigits = s.replaceAll(RegExp(r'\D'), '');
    if (onlyDigits.length == 13 || onlyDigits.length == 14) {
      return {'gtin': onlyDigits, 'validade': '', 'lote': ''};
    }
    return {'gtin': '', 'validade': '', 'lote': ''};
  }

  String formatValidadeFromGS1(String rawDate) {
    if (rawDate.isEmpty) return '';
    if (rawDate.length != 6) return rawDate;
    final year = int.parse('20${rawDate.substring(0, 2)}');
    final month = int.parse(rawDate.substring(2, 4));
    final day = int.parse(rawDate.substring(4, 6));
    try {
      final dt = DateTime(year, month, day);
      return DateFormat('dd/MM/yyyy').format(dt);
    } catch (_) {
      return rawDate;
    }
  }

  String formatValidadeDb(dynamic value) {
    if (value == null) return '';
    if (value is String) {
      try {
        final dt = DateTime.parse(value);
        return DateFormat('dd/MM/yyyy').format(dt);
      } catch (_) {
        return value;
      }
    }
    if (value is DateTime) {
      return DateFormat('dd/MM/yyyy').format(value);
    }
    return value.toString();
  }

  /// Retorna yyyy-MM-dd ou null
  String? _validadeToIsoString(String? validadeFormatted) {
    if (validadeFormatted == null || validadeFormatted.isEmpty) return null;
    try {
      if (RegExp(r'^\d{2}/\d{2}/\d{4}$').hasMatch(validadeFormatted)) {
        final parts = validadeFormatted.split('/');
        final dt = DateTime(
            int.parse(parts[2]), int.parse(parts[1]), int.parse(parts[0]));
        return DateFormat('yyyy-MM-dd').format(dt);
      }
      final dt = DateTime.parse(validadeFormatted);
      return DateFormat('yyyy-MM-dd').format(dt);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> buscarMedicamentoPorGTIN(String gtin) async {
    final gtinClean = gtin.trim().replaceAll(RegExp(r'\D'), '');
    try {
      print('Query exact for: "$gtinClean"');
      final exact = await Supabase.instance.client
          .from('medicamentos')
          .select('id,gtin,nome,dosagem,forma,fabricante,validade,lote')
          .eq('gtin', gtinClean)
          .maybeSingle() as Map<String, dynamic>?;
      print('Exact result: $exact');
      if (exact != null) return exact;

      print('Trying ilike fallback for pattern: %$gtinClean%');
      final ilikeRes = await Supabase.instance.client
          .from('medicamentos')
          .select('id,gtin,nome,dosagem,forma,fabricante,validade,lote')
          .ilike('gtin', '%$gtinClean%');
      print('Ilike result: $ilikeRes');
      if (ilikeRes is List && ilikeRes.isNotEmpty)
        return ilikeRes.first as Map<String, dynamic>;
      return null;
    } catch (e) {
      print('Erro na query Supabase: $e');
      setState(() => _erro = 'Erro ao consultar o banco: $e');
      return null;
    }
  }

  void _processarCodigoRaw(String? rawValue) {
    _debounce(() => _processarCodigo(rawValue));
  }

  Future<void> _processarCodigo(String? rawValue) async {
    if (!_isScanning) {
      print('Ignored scan; _isScanning=false');
      return;
    }
    if (rawValue == null || rawValue.trim().isEmpty) {
      setState(() => _erro = 'Código inválido ou nulo');
      return;
    }

    setState(() {
      _isScanning = false;
      _erro = null;
      _medicamento = null;
    });

    print('DETECT: raw="$rawValue" length=${rawValue.length}');
    final parsed = parseGS1(rawValue);
    String gtin = parsed['gtin']!.trim();
    String validadeDoCodigo = parsed['validade'] ?? '';
    String loteDoCodigo = parsed['lote'] ?? '';

    if (gtin.isEmpty) {
      final onlyDigits = rawValue.replaceAll(RegExp(r'\D'), '');
      if (onlyDigits.length == 13 || onlyDigits.length == 14) {
        gtin = onlyDigits;
      }
    }

    if (gtin.isEmpty) {
      setState(() {
        _erro = 'Formato GS1 ou GTIN não reconhecido';
        _isScanning = true;
      });
      return;
    }

    print('GTIN prepared: "$gtin" (raw="$rawValue")');
    final resultado = await buscarMedicamentoPorGTIN(gtin);
    if (resultado == null) {
      setState(() {
        _erro = 'Medicamento não encontrado no banco';
        _isScanning = true;
      });
      return;
    }

    final nome = resultado['nome']?.toString() ?? '';
    final dosagem = resultado['dosagem']?.toString() ?? '';
    final forma = resultado['forma']?.toString() ?? '';
    final fabricante = resultado['fabricante']?.toString() ?? '';
    final validadeDb = formatValidadeDb(resultado['validade']);
    final loteDb = resultado['lote']?.toString() ?? '';
    final validadeFinal = (validadeDb.isNotEmpty)
        ? validadeDb
        : formatValidadeFromGS1(validadeDoCodigo);
    final loteFinal = (loteDb.isNotEmpty) ? loteDb : loteDoCodigo;

    final mapa = <String, dynamic>{
      'id': resultado['id'],
      'gtin': gtin,
      'nome': nome,
      'dosagem': dosagem,
      'forma': forma,
      'fabricante': fabricante,
      'validade': validadeFinal,
      'lote': loteFinal,
      'raw_scanned': rawValue,
    };

    print('Prepared medicamento map: $mapa');
    setState(() {
      _medicamento = mapa;
      _erro = null;
    });
  }

  Future<Map<String, dynamic>?> _gravarHistorico(
      Map<String, dynamic> mapa, int quantity, String movementType) async {
    try {
      final validadeIso = _validadeToIsoString(mapa['validade']?.toString());
      final payload = <String, dynamic>{
        'medicamento_id': mapa['id'],
        'gtin': mapa['gtin'],
        'nome': mapa['nome'],
        'dosagem': mapa['dosagem'],
        'forma': mapa['forma'],
        'fabricante': mapa['fabricante'],
        'validade': validadeIso,
        'lote': mapa['lote'],
        'raw_scanned': mapa['raw_scanned'],
        'approved': true,
        'quantity': quantity,
        'movement_type': movementType,
      };

      print('Inserting scan_history payload: $payload');
      final res = await Supabase.instance.client
          .from('scan_history')
          .insert([payload]).select();
      print('Insert response: $res');
      if (res is List && res.isNotEmpty) {
        final row = res.first as Map<String, dynamic>;
        return row;
      }
      return null;
    } catch (e) {
      print('Insert error: $e');
      rethrow;
    }
  }

  Future<void> _onAprovarPressed() async {
    if (_medicamento == null) return;

    final result = await showModalBottomSheet<_ApproveResult>(
      context: context,
      isDismissible: false,
      isScrollControlled: true,
      useRootNavigator: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => _ApproveBottomSheet(medicamento: _medicamento!),
    );

    if (result == null) {
      setState(() => _isScanning = true);
      return;
    }

    final scaffold = ScaffoldMessenger.of(context);
    scaffold.showSnackBar(
        const SnackBar(content: Text('Registrando movimentação...')));

    try {
      final insertedRow = await _gravarHistorico(
          _medicamento!, result.quantity, result.movementType);

      // Prepara mapa final que será retornado ao chamador
      final mapaEnviado = Map<String, dynamic>.from(_medicamento!);
      mapaEnviado['quantity'] = result.quantity;
      mapaEnviado['movement_type'] = result.movementType;
      if (insertedRow != null) {
        mapaEnviado['scan_history_row'] = insertedRow;
      }

      // Chama callback local se fornecido
      widget.onScanned?.call(mapaEnviado);

      // Fecha o scanner retornando o mapa ao chamador que usou Navigator.push
      if (mounted) Navigator.of(context).pop(mapaEnviado);

      scaffold.hideCurrentSnackBar();
      scaffold.showSnackBar(const SnackBar(
          content: Text('Movimentação registrada com sucesso'),
          backgroundColor: Colors.green));
    } catch (e) {
      scaffold.hideCurrentSnackBar();
      scaffold.showSnackBar(SnackBar(
          content: Text('Erro ao registrar movimentação: $e'),
          backgroundColor: Colors.red));
      setState(() {
        _isScanning = true;
        _erro = 'Erro ao gravar: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _medicamento = null;
          _isScanning = true;
          _erro = null;
        });
      }
    }
  }

  void _cancelarMedicamento() {
    setState(() {
      _medicamento = null;
      _isScanning = true;
      _erro = null;
    });
  }

  Widget _buildMedCard(
      Map<String, dynamic> m, double widthFactor, double textScale) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: EdgeInsets.symmetric(
          horizontal: 12 * widthFactor, vertical: 8 * widthFactor),
      child: Padding(
        padding: EdgeInsets.all(14 * widthFactor),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 56 * widthFactor,
              height: 56 * widthFactor,
              decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(8)),
              child: Icon(Icons.local_hospital,
                  color: Colors.blue, size: 30 * widthFactor),
            ),
            SizedBox(width: 12 * widthFactor),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m['nome'] ?? '',
                        style: TextStyle(
                            fontSize: 16 * textScale,
                            fontWeight: FontWeight.w600)),
                    SizedBox(height: 4 * widthFactor),
                    Text('${m['dosagem'] ?? ''} • ${m['forma'] ?? ''}',
                        style: TextStyle(
                            color: Colors.grey.shade700,
                            fontSize: 13 * textScale)),
                  ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('GTIN',
                  style: TextStyle(
                      color: Colors.grey.shade600, fontSize: 12 * textScale)),
              SizedBox(height: 4 * widthFactor),
              Text(m['gtin'] ?? '',
                  style: TextStyle(
                      fontWeight: FontWeight.w500, fontSize: 13 * textScale)),
            ]),
          ]),
          SizedBox(height: 12 * widthFactor),
          Row(children: [
            Icon(Icons.calendar_today,
                size: 16 * widthFactor, color: Colors.grey.shade600),
            SizedBox(width: 6 * widthFactor),
            Flexible(
                child: Text(m['validade'] ?? '-',
                    style: TextStyle(
                        color: Colors.grey.shade800,
                        fontSize: 13 * textScale))),
            SizedBox(width: 18 * widthFactor),
            Icon(Icons.confirmation_number,
                size: 16 * widthFactor, color: Colors.grey.shade600),
            SizedBox(width: 6 * widthFactor),
            Flexible(
                child: Text(m['lote'] ?? '-',
                    style: TextStyle(
                        color: Colors.grey.shade800,
                        fontSize: 13 * textScale))),
            const Spacer(),
            Icon(Icons.factory,
                size: 16 * widthFactor, color: Colors.grey.shade600),
            SizedBox(width: 6 * widthFactor),
            Flexible(
                child: Text(m['fabricante'] ?? '-',
                    style: TextStyle(
                        color: Colors.grey.shade800,
                        fontSize: 13 * textScale))),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return LayoutBuilder(builder: (context, constraints) {
      final isPortrait = mq.orientation == Orientation.portrait;
      final width = constraints.maxWidth;
      final widthFactor = (width < 360) ? 0.85 : (width < 480 ? 0.95 : 1.0);
      final textScale = (width < 360) ? 0.9 : (width < 480 ? 1.0 : 1.05);
      final scannerFlex = isPortrait ? 6 : 5;
      final infoFlex = isPortrait ? 4 : 5;

      return Scaffold(
        appBar: AppBar(title: const Text('Scanner de Medicamentos')),
        body: Column(children: [
          Expanded(
            flex: scannerFlex,
            child: Container(
              color: Colors.black,
              child: MobileScanner(
                fit: BoxFit.cover,
                onDetect: (capture) {
                  if (capture.barcodes.isEmpty) return;
                  final barcode = capture.barcodes.first;
                  final raw = barcode.rawValue;
                  _processarCodigoRaw(raw);
                },
              ),
            ),
          ),
          if (_erro != null)
            Padding(
                padding: EdgeInsets.all(8.0 * widthFactor),
                child: Text(_erro!, style: const TextStyle(color: Colors.red))),
          Expanded(
            flex: infoFlex,
            child: Container(
              width: double.infinity,
              padding: EdgeInsets.all(12.0 * widthFactor),
              child: _medicamento == null
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                          Icon(Icons.qr_code_scanner,
                              size: 48 * widthFactor,
                              color: Colors.grey.shade500),
                          SizedBox(height: 10 * widthFactor),
                          Text(
                              _isScanning
                                  ? 'Aponte a câmera para o código'
                                  : 'Processando...',
                              style: TextStyle(
                                  color: Colors.grey.shade700,
                                  fontSize: 14 * textScale)),
                          SizedBox(height: 12 * widthFactor),
                          SizedBox(
                            width: width * 0.6,
                            child: ElevatedButton.icon(
                              onPressed: () => setState(() {
                                _isScanning = true;
                                _erro = null;
                              }),
                              icon: const Icon(Icons.refresh),
                              label: const Text('Reativar scanner'),
                            ),
                          ),
                        ])
                  : SingleChildScrollView(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildMedCard(
                                _medicamento!, widthFactor, textScale),
                            SizedBox(height: 8 * widthFactor),
                            Padding(
                              padding: EdgeInsets.symmetric(
                                  horizontal: 12.0 * widthFactor),
                              child: Row(children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    icon: const Icon(Icons.check),
                                    label: const Text('Aprovar'),
                                    onPressed: _onAprovarPressed,
                                    style: ElevatedButton.styleFrom(
                                        padding: EdgeInsets.symmetric(
                                            vertical: 14 * widthFactor)),
                                  ),
                                ),
                                SizedBox(width: 12 * widthFactor),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    icon: const Icon(Icons.close),
                                    label: const Text('Cancelar'),
                                    onPressed: _cancelarMedicamento,
                                    style: OutlinedButton.styleFrom(
                                        padding: EdgeInsets.symmetric(
                                            vertical: 14 * widthFactor)),
                                  ),
                                ),
                              ]),
                            ),
                            SizedBox(height: 8 * widthFactor),
                          ]),
                    ),
            ),
          ),
        ]),
      );
    });
  }
}

class _ApproveResult {
  final int quantity;
  final String movementType;
  _ApproveResult(this.quantity, this.movementType);
}

class _ApproveBottomSheet extends StatefulWidget {
  final Map<String, dynamic> medicamento;
  const _ApproveBottomSheet({required this.medicamento});
  @override
  State<_ApproveBottomSheet> createState() => _ApproveBottomSheetState();
}

class _ApproveBottomSheetState extends State<_ApproveBottomSheet> {
  int _quantity = 1;
  String _movementType = 'entrada';
  bool _isSubmitting = false;
  late TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: '1');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _inc() {
    setState(() {
      _quantity++;
      _controller.text = '$_quantity';
    });
  }

  void _dec() {
    if (_quantity > 1) {
      setState(() {
        _quantity--;
        _controller.text = '$_quantity';
      });
    }
  }

  void _onTypeSelect(String type) => setState(() => _movementType = type);

  Future<void> _onConfirm() async {
    final parsed = int.tryParse(_controller.text.trim());
    if (parsed == null || parsed <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Informe uma quantidade válida')));
      return;
    }
    setState(() => _isSubmitting = true);
    await Future.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    Navigator.of(context).pop(_ApproveResult(parsed, _movementType));
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final maxHeight = media.size.height * 0.9;
    final med = widget.medicamento;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4))),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                  child: Text('Confirmar movimentação',
                      style: Theme.of(context).textTheme.titleMedium)),
              IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close)),
            ]),
            const SizedBox(height: 6),
            ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.local_pharmacy, color: Colors.blue),
                title: Text(med['nome'] ?? ''),
                subtitle:
                    Text('${med['dosagem'] ?? ''} • ${med['forma'] ?? ''}')),
            const SizedBox(height: 8),
            LayoutBuilder(builder: (context, constraints) {
              final narrow = constraints.maxWidth < 420;
              if (narrow) {
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Quantidade',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Row(children: [
                        IconButton(
                            onPressed: _dec,
                            icon: const Icon(Icons.remove_circle_outline)),
                        Expanded(
                          child: SizedBox(
                            height: 44,
                            child: TextField(
                              controller: _controller,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              decoration: const InputDecoration(
                                  border: OutlineInputBorder(), isDense: true),
                              onChanged: (v) {
                                final n = int.tryParse(v.trim()) ?? 1;
                                setState(() => _quantity = (n <= 0) ? 1 : n);
                              },
                            ),
                          ),
                        ),
                        IconButton(
                            onPressed: _inc,
                            icon: const Icon(Icons.add_circle_outline)),
                      ]),
                      const SizedBox(height: 12),
                      const Text('Tipo',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Row(children: [
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _movementType == 'entrada'
                                  ? Colors.green.shade50
                                  : null,
                              foregroundColor: _movementType == 'entrada'
                                  ? Colors.green.shade700
                                  : null,
                            ),
                            onPressed: () => _onTypeSelect('entrada'),
                            child: Column(children: const [
                              Icon(Icons.arrow_downward),
                              SizedBox(height: 4),
                              Text('Entrada')
                            ]),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _movementType == 'saida'
                                  ? Colors.red.shade50
                                  : null,
                              foregroundColor: _movementType == 'saida'
                                  ? Colors.red.shade700
                                  : null,
                            ),
                            onPressed: () => _onTypeSelect('saida'),
                            child: Column(children: const [
                              Icon(Icons.arrow_upward),
                              SizedBox(height: 4),
                              Text('Saída')
                            ]),
                          ),
                        ),
                      ]),
                    ]);
              } else {
                return Row(children: [
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Quantidade',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 6),
                          Row(children: [
                            IconButton(
                                onPressed: _dec,
                                icon: const Icon(Icons.remove_circle_outline)),
                            SizedBox(
                              width: 120,
                              child: TextField(
                                controller: _controller,
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                decoration: const InputDecoration(
                                    border: OutlineInputBorder(),
                                    isDense: true),
                                onChanged: (v) {
                                  final n = int.tryParse(v.trim()) ?? 1;
                                  setState(() => _quantity = (n <= 0) ? 1 : n);
                                },
                              ),
                            ),
                            IconButton(
                                onPressed: _inc,
                                icon: const Icon(Icons.add_circle_outline)),
                          ]),
                        ]),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Tipo',
                              style: TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 6),
                          Container(
                            decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.grey.shade100),
                            child: Row(children: [
                              Expanded(
                                child: InkWell(
                                  onTap: () => _onTypeSelect('entrada'),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    decoration: _movementType == 'entrada'
                                        ? BoxDecoration(
                                            color: Colors.green.shade50,
                                            borderRadius:
                                                BorderRadius.circular(8))
                                        : null,
                                    child: Column(children: [
                                      Icon(Icons.arrow_downward,
                                          color: _movementType == 'entrada'
                                              ? Colors.green
                                              : Colors.grey),
                                      const SizedBox(height: 4),
                                      Text('Entrada',
                                          style: TextStyle(
                                              color: _movementType == 'entrada'
                                                  ? Colors.green.shade700
                                                  : Colors.grey)),
                                    ]),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: InkWell(
                                  onTap: () => _onTypeSelect('saida'),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 10),
                                    decoration: _movementType == 'saida'
                                        ? BoxDecoration(
                                            color: Colors.red.shade50,
                                            borderRadius:
                                                BorderRadius.circular(8))
                                        : null,
                                    child: Column(children: [
                                      Icon(Icons.arrow_upward,
                                          color: _movementType == 'saida'
                                              ? Colors.red
                                              : Colors.grey),
                                      const SizedBox(height: 4),
                                      Text('Saída',
                                          style: TextStyle(
                                              color: _movementType == 'saida'
                                                  ? Colors.red.shade700
                                                  : Colors.grey)),
                                    ]),
                                  ),
                                ),
                              ),
                            ]),
                          ),
                        ]),
                  ),
                ]);
              }
            }),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                    onPressed: _isSubmitting
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: const Text('Cancelar')),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _isSubmitting ? null : _onConfirm,
                  child: _isSubmitting
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Text('Confirmar'),
                ),
              ),
            ]),
            const SizedBox(height: 12),
          ]),
        ),
      ),
    );
  }
}
