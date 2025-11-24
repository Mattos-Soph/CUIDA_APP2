import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:intl/intl.dart';
import 'package:cuida_app/src/core/theme/app_colors.dart';
import 'package:cuida_app/src/features/map/health_units_mock.dart';
import 'package:cuida_app/src/features/map/request_delivery_screen.dart';
import 'package:cuida_app/src/features/map/pending_deliveries_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  List<UnidadeSaude> _units = [];
  bool _loading = true;
  String? _error;
  int? _unidadeIdUsuario;
  int? _funcionarioIdUsuario; // NOVO: Armazena o ID do funcionário
  final MapController _mapController = MapController();
  final supabase = Supabase.instance.client;

  bool _mapCentered = false;
  final Color primaryColor = Colors.blue.shade700;

  @override
  void initState() {
    super.initState();
    // REMOVIDA A CHAMADA PROBLEMÁTICA DO INTL
    _loadUserUnitAndData();
  }

  void _centerMapIfNecessary() {
    if (!_mapCentered && _units.isNotEmpty && _error == null && !_loading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _units.isNotEmpty) {
          _mapController.move(_units.first.coordenadas, 15.0);
          _mapCentered = true;
        }
      });
    }
  }

  Future<void> _loadUserUnitAndData() async {
    setState(() {
      _loading = true;
      _error = null;
      _mapCentered = false;
    });

    try {
      final user = supabase.auth.currentUser;
      if (user == null) {
        if (mounted) {
          setState(() {
            _error = 'Erro: Usuário não está logado. Por favor, faça login.';
            _loading = false;
          });
        }
        return;
      }

      // 1. BUSCA O ID DA UNIDADE E DO FUNCIONÁRIO
      final funcionarioRes = await supabase
          .from('funcionario')
          .select('id_unidade, id_funcionario') // Buscando id_funcionario
          .eq('funcionario_uid', user.id)
          .single();

      final userUnitId = funcionarioRes['id_unidade'] as int?;
      _funcionarioIdUsuario =
          funcionarioRes['id_funcionario'] as int?; // ARMAZENANDO

      if (userUnitId == null || _funcionarioIdUsuario == null) {
        throw Exception('Dados do funcionário incompletos ou não encontrados.');
      }
      _unidadeIdUsuario = userUnitId;

      // 2. CARREGA APENAS A UNIDADE DO USUÁRIO
      final units =
          await carregarUnidadesDoSupabase(unidadeId: _unidadeIdUsuario);

      if (mounted) {
        setState(() {
          _units = units;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Erro ao carregar dados: ${e.toString()}';
          _loading = false;
        });
      }
    }
  }

  Color _getMarkerColor(UnidadeSaude unit) {
    if (unit.estoque.isEmpty) return Colors.red;
    final minQ = unit.estoque
        .map((e) => e.quantidade)
        .fold<int>(999999, (prev, q) => q < prev ? q : prev);
    if (minQ == 0) return Colors.red;
    if (minQ < 30) return Colors.orange;
    return AppColors.verdeFolha;
  }

  void _openUnit(UnidadeSaude unit) {
    _mapController.move(unit.coordenadas, 15.0);
    Future.delayed(
        const Duration(milliseconds: 300), () => _showUnitDetails(unit));
  }

  // Widget helper para linhas de informação
  Widget _buildInfoRow(IconData icon, String label, String value, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(
              child:
                  Text('$label: $value', style: const TextStyle(fontSize: 14))),
        ],
      ),
    );
  }

  void _showUnitDetails(UnidadeSaude unit) {
    // Captura o locale atual do contexto para formatação
    final currentLocale = Localizations.localeOf(context).toString();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.35,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, controller) => Padding(
          padding: const EdgeInsets.all(16),
          child: ListView(
            controller: controller,
            children: [
              Center(
                  child: Container(
                      width: 48,
                      height: 6,
                      decoration: BoxDecoration(
                          color: Colors.grey[300],
                          borderRadius: BorderRadius.circular(6)))),
              const SizedBox(height: 16),

              // TÍTULO
              Text(unit.nome,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold, color: primaryColor)),
              const SizedBox(height: 16),

              // 1. DADOS DE CONTATO
              Card(
                elevation: 2,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Detalhes da Unidade',
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600)),
                      const Divider(height: 10),
                      _buildInfoRow(Icons.location_on, 'Endereço',
                          unit.endereco, Colors.blue),
                      _buildInfoRow(
                          Icons.phone,
                          'Telefone',
                          unit.telefone.isNotEmpty
                              ? unit.telefone
                              : 'Não informado',
                          Colors.green),
                      _buildInfoRow(
                          Icons.access_time,
                          'Horário',
                          '${unit.horaAbertura} - ${unit.horaFechamento}',
                          Colors.grey.shade600),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // 2. AÇÕES
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.delivery_dining),
                      label: const Text('Agendar entrega'),
                      onPressed: () async {
                        final result = await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => RequestDeliveryScreen(
                                  unidadeId: unit.id, nomeUnidade: unit.nome)),
                        );
                        if (result != null && mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Agendamento criado!')));
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.history),
                      label: const Text('Histórico'),
                      onPressed: () => _showDeliveryHistory(unit),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: primaryColor,
                        side: BorderSide(color: primaryColor),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 3. ESTOQUE
              Text('💊 Estoque Atual',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600)),
              const Divider(height: 10),

              if (unit.estoque.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16.0),
                  child: Center(
                      child:
                          Text('Nenhum estoque registrado para esta unidade.')),
                )
              else
                ...unit.estoque.map((med) {
                  final bool isLowStock = med.quantidade < 30;
                  // Usar o locale capturado para formatar a data
                  final vencimentoStr = med.dataVencimento != null
                      ? ' • Venc: ${DateFormat('dd/MM/yyyy', currentLocale).format(med.dataVencimento!)}'
                      : '';

                  return Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                        side: isLowStock
                            ? BorderSide(color: Colors.red.shade300, width: 1.5)
                            : BorderSide.none),
                    elevation: 1,
                    child: ListTile(
                      leading: CircleAvatar(
                          backgroundColor: primaryColor.withOpacity(0.1),
                          child: const Icon(Icons.inventory_2,
                              color: Colors.blue)),
                      title: Text(med.nomeMedicamento,
                          style: const TextStyle(fontWeight: FontWeight.w500)),
                      subtitle: med.lote != null
                          ? Text('Lote: ${med.lote}$vencimentoStr')
                          : const Text('Sem Lote/Validade'),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('${med.quantidade} un.',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: isLowStock
                                    ? Colors.red.shade700
                                    : Colors.black,
                              )),
                          if (isLowStock)
                            const Text('Estoque Baixo',
                                style:
                                    TextStyle(color: Colors.red, fontSize: 10)),
                        ],
                      ),
                    ),
                  );
                }),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  // --- Funções Auxiliares (mantidas e adaptadas) ---
  int _safeInt(dynamic v, [int fallback = 0]) {
    if (v == null) return fallback;
    if (v is int) return v;
    return int.tryParse(v.toString()) ?? fallback;
  }

  Future<void> _showDeliveryHistory(UnidadeSaude unit) async {
    final supabase = Supabase.instance.client;
    final currentLocale = Localizations.localeOf(context).toString();

    showDialog(
        context: context,
        builder: (context) => const Center(child: CircularProgressIndicator()),
        barrierDismissible: false);

    try {
      final entregasRes = await supabase
          .from('entregas')
          .select()
          .eq('id_unidade', unit.id)
          .order('data_entrega', ascending: false);
      final entregas = (entregasRes as List<dynamic>?) ?? [];

      final entregaIds =
          entregas.map((e) => (e as Map<String, dynamic>)['id']).toList();

      List<dynamic> itens = [];
      if (entregaIds.isNotEmpty) {
        final itensRes = await supabase
            .from('itens_entrega')
            .select()
            .filter('entrega_id', 'in', entregaIds);
        itens = (itensRes as List<dynamic>?) ?? [];
      } else {
        itens = [];
      }

      // Fecha o loading
      if (mounted) Navigator.pop(context);

      // Mostra o histórico
      if (mounted) {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
          builder: (modalContext) {
            return DraggableScrollableSheet(
              initialChildSize: 0.8,
              minChildSize: 0.35,
              maxChildSize: 0.98,
              expand: false,
              builder: (_, controller) {
                return Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      Center(
                          child: Container(
                              width: 48,
                              height: 6,
                              decoration: BoxDecoration(
                                  color: Colors.grey[300],
                                  borderRadius: BorderRadius.circular(6)))),
                      const SizedBox(height: 12),
                      Text('Histórico de Entregas - ${unit.nome}',
                          style: Theme.of(modalContext).textTheme.titleLarge),
                      const Divider(),
                      Expanded(
                        child: ListView.builder(
                          controller: controller,
                          itemCount: entregas.length,
                          itemBuilder: (_, idx) {
                            final e = Map<String, dynamic>.from(
                                entregas[idx] as Map<String, dynamic>);
                            final eId = e['id'];
                            final itensDaEntrega = itens
                                .where((i) =>
                                    (i as Map<String, dynamic>)['entrega_id'] ==
                                    eId)
                                .map((i) => Map<String, dynamic>.from(
                                    i as Map<String, dynamic>))
                                .toList();

                            final status = e['status'] as String? ?? 'pendente';
                            final statusColor = status == 'concluido'
                                ? Colors.green
                                : (status == 'parcial'
                                    ? Colors.orange
                                    : Colors.blueGrey);
                            final statusIcon = status == 'concluido'
                                ? Icons.check_circle
                                : (status == 'parcial'
                                    ? Icons.warning
                                    : Icons.schedule);

                            return Card(
                              margin: const EdgeInsets.symmetric(vertical: 8),
                              elevation: 3,
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                              child: ExpansionTile(
                                leading: Icon(statusIcon, color: statusColor),
                                title: Text('Entrega ID: $eId',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold)),
                                subtitle:
                                    Text('Status: ${status.toUpperCase()}'),
                                trailing: Text(
                                    // Usa o locale capturado para formatação de data
                                    'Data: ${DateFormat('dd/MM/yyyy', currentLocale).format(DateTime.parse(e['data_entrega']))}',
                                    style: const TextStyle(fontSize: 12)),
                                children: itensDaEntrega.map((item) {
                                  final planned = _safeInt(item['quantidade']);
                                  final received =
                                      _safeInt(item['quantidade_recebida']);
                                  final isFullyReceived = received >= planned;
                                  final itemStatusColor = isFullyReceived
                                      ? Colors.green.shade700
                                      : (received > 0
                                          ? Colors.orange.shade700
                                          : Colors.red.shade700);

                                  return ListTile(
                                      title: Text(item['medicamento'],
                                          style: TextStyle(
                                              color: itemStatusColor)),
                                      subtitle: Text(
                                          'Planejado: $planned un. | Recebido: $received un.'),
                                      trailing: isFullyReceived
                                          ? const Icon(Icons.done_all,
                                              color: Colors.green)
                                          : null,
                                      onTap: () =>
                                          _showConfirmationModalForHistory(
                                              modalContext,
                                              unit,
                                              eId as int,
                                              item));
                                }).toList(),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      }
    } catch (e) {
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Erro ao carregar histórico: ${e.toString()}')));
      }
    }
  }

  Future<void> _showConfirmationModalForHistory(BuildContext context,
      UnidadeSaude unit, int entregaId, Map<String, dynamic> item) async {
    final supabase = Supabase.instance.client;
    final TextEditingController qtyController = TextEditingController(
        text: (_safeInt(item['quantidade_recebida'])).toString());

    if (_funcionarioIdUsuario == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Erro: ID do funcionário não carregado.')));
      }
      return;
    }
    final int funcionarioId = _funcionarioIdUsuario!;
    final int itemId = item['id'] as int;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Conferir Item - ${item['medicamento']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Planejado: ${item['quantidade']} un.',
                style: const TextStyle(fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            TextField(
              controller: qtyController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Quantidade recebida',
                  border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child:
                  const Text('Cancelar', style: TextStyle(color: Colors.red))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final received = int.tryParse(qtyController.text) ?? 0;

    try {
      // 1. Atualizar itens_entrega
      await supabase
          .from('itens_entrega')
          .update({'quantidade_recebida': received}).eq('id', itemId);

      // 2. Inserir registro_recebimento
      await supabase.from('registro_recebimento').insert({
        'entrega_id': entregaId,
        'item_entrega_id': itemId,
        'funcionario_uid': supabase.auth.currentUser?.id,
        'funcionario_id': funcionarioId, // ID DO FUNCIONÁRIO CORRETO
        'quantidade_planejada': item['quantidade'],
        'quantidade_recebida': received,
        'diferenca': (received - _safeInt(item['quantidade'])),
      });

      // 3. (OPCIONAL) Inserir movimentacao_estoque - Lógica de estoque não implementada no MapScreen

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('Conferência do item ${item['medicamento']} registrada.'),
          backgroundColor: Colors.green,
        ));
        _showDeliveryHistory(unit);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erro ao registrar conferência: ${e.toString()}'),
          backgroundColor: Colors.red,
        ));
      }
    }
  }

  String _formatDate(dynamic dateValue) {
    try {
      if (dateValue == null) return '-';
      DateTime dt;
      if (dateValue is String)
        dt = DateTime.parse(dateValue);
      else if (dateValue is DateTime)
        dt = dateValue;
      else
        dt = DateTime.parse(dateValue.toString());
      // Usa o locale do ambiente
      return DateFormat('dd/MM/yyyy').format(dt);
    } catch (_) {
      return dateValue?.toString() ?? '-';
    }
  }

  @override
  Widget build(BuildContext context) {
    _centerMapIfNecessary();

    if (_loading)
      return Scaffold(
          appBar: AppBar(title: const Text('Mapa de Unidades')),
          body: const Center(child: CircularProgressIndicator()));
    if (_error != null)
      return Scaffold(
          appBar: AppBar(title: const Text('Mapa de Unidades')),
          body: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 12),
            ElevatedButton(
                onPressed: _loadUserUnitAndData,
                child: const Text('Tentar novamente'))
          ])));

    final initialCenter =
        _units.isNotEmpty ? _units.first.coordenadas : LatLng(-22.217, -49.950);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Minha Unidade'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
              icon: const Icon(Icons.list_alt),
              tooltip: 'Entregas Pendentes',
              onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const PendingDeliveriesScreen()))),
          IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Atualizar',
              onPressed: _loadUserUnitAndData),
        ],
      ),
      body: FlutterMap(
        mapController: _mapController,
        options: MapOptions(initialCenter: initialCenter, initialZoom: 15.0),
        children: [
          TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'),
          MarkerLayer(
            markers: _units
                .where((u) =>
                    u.coordenadas.latitude != 0.0 ||
                    u.coordenadas.longitude != 0.0)
                .map<Marker>((unit) {
              return Marker(
                point: unit.coordenadas,
                width: 40,
                height: 40,
                child: GestureDetector(
                  onTap: () => _openUnit(unit),
                  child: Column(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: _getMarkerColor(unit),
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withOpacity(0.25),
                                blurRadius: 4,
                                offset: const Offset(0, 2))
                          ],
                        ),
                        child: const Icon(Icons.location_on,
                            color: Colors.white, size: 18),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
      floatingActionButton: _units.isEmpty
          ? null
          : FloatingActionButton(
              backgroundColor: primaryColor,
              foregroundColor: Colors.white,
              child: const Icon(Icons.my_location),
              onPressed: () =>
                  _mapController.move(_units.first.coordenadas, 15.0)),
    );
  }
}
