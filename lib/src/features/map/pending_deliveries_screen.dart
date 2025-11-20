import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class PendingDeliveriesScreen extends StatefulWidget {
  const PendingDeliveriesScreen({super.key});

  @override
  State<PendingDeliveriesScreen> createState() =>
      _PendingDeliveriesScreenState();
}

class _PendingDeliveriesScreenState extends State<PendingDeliveriesScreen> {
  final supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _deliveries = [];
  bool _loading = true;
  final Set<int> _processingItems = {};

  // Cores de status aprimoradas
  final Color primaryColor = Colors.blue.shade700;
  final Color confirmColor = Colors.green.shade600;
  final Color warningColor = Colors.orange.shade600;

  @override
  void initState() {
    super.initState();
    // REMOVIDO: Intl.defaultLocale = 'pt_BR'; (Causa o LocaleDataException)
    _loadPendingDeliveries();
  }

  int _safeInt(dynamic v, [int fallback = 0]) {
    if (v == null) return fallback;
    if (v is int) return v;
    return int.tryParse(v.toString()) ?? fallback;
  }

  Future<void> _loadPendingDeliveries() async {
    setState(() => _loading = true);
    try {
      final user = supabase.auth.currentUser;
      if (user == null) {
        if (mounted) {
          setState(() {
            _loading = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Por favor, faça login para ver as entregas.')));
        }
        return;
      }

      print('DEBUG: buscando id_unidade do funcionário para uid=${user.id}');
      final funcionarioRes = await supabase
          .from('funcionario')
          .select('id_unidade')
          .eq('funcionario_uid', user.id)
          .maybeSingle();

      final userUnitId = funcionarioRes == null
          ? null
          : (funcionarioRes['id_unidade'] is int
              ? funcionarioRes['id_unidade'] as int
              : int.tryParse(funcionarioRes['id_unidade']?.toString() ?? ''));

      if (userUnitId == null) {
        throw Exception('Dados do funcionário incompletos ou não encontrados.');
      }
      print('DEBUG: id_unidade do usuário = $userUnitId');

      final entregasRes = await supabase
          .from('entregas')
          .select()
          .not('status', 'eq', 'concluido')
          .eq('id_unidade', userUnitId)
          .order('data_entrega', ascending: true);
      final entregas = (entregasRes as List<dynamic>?) ?? [];
      print('DEBUG: ${entregas.length} entregas obtidas (não concluídas)');

      final entregaIds = entregas.map((e) => e['id']).toList();

      List<dynamic> itens = [];
      if (entregaIds.isNotEmpty) {
        final itensRes = await supabase
            .from('itens_entrega')
            .select('*')
            .filter('entrega_id', 'in', entregaIds);
        final itensList = (itensRes as List<dynamic>?) ?? [];

        // FILTRO: Inclui itens onde quantidade_recebida é NULL ou < quantidade.
        itens = itensList.where((i) {
          final received = (i as Map<String, dynamic>)['quantidade_recebida'];
          final planned = _safeInt(i['quantidade']);

          if (received == null)
            return true; // Inclui se ainda não foi recebido (NULL)

          return _safeInt(received) < planned; // Inclui se for parcial
        }).toList();

        print(
            'DEBUG: ${itens.length} itens pendentes após filtro por quantidade');
      } else {
        itens = [];
        print('DEBUG: nenhuma entrega encontrada para a unidade');
      }

      final List<Map<String, dynamic>> deliveries = [];

      for (var item in itens) {
        final it = Map<String, dynamic>.from(item as Map<String, dynamic>);

        final foundList =
            entregas.where((e) => e['id'] == it['entrega_id']).toList();
        Map<String, dynamic>? entrega = foundList.isNotEmpty
            ? Map<String, dynamic>.from(foundList.first as Map<String, dynamic>)
            : null;

        if (entrega != null) {
          final unidadeNome = entrega['unidade_nome'] ?? 'Unidade Desconhecida';
          deliveries.add({
            'item_id': it['id'],
            'entrega_id': it['entrega_id'],
            'unidade': unidadeNome,
            'unidade_id': entrega['id_unidade'],
            'data': entrega['data_entrega'],
            'hora': entrega['hora_entrega'] ?? '',
            'medicamento': it['medicamento'],
            'quantidade': it['quantidade'],
            'quantidade_recebida': it['quantidade_recebida'] ?? 0,
            'id_medicamento': it['id_medicamento'],
            'id_lote': it['id_lote'],
          });
        }
      }

      if (mounted) {
        setState(() {
          _deliveries = deliveries;
          _loading = false;
        });
      }
    } on PostgrestException catch (e) {
      print(
          'ERRO _loadPendingDeliveries: PostgrestException(${e.message}, code: ${e.code}, details: ${e.details}, hint: ${e.hint})');
      if (mounted) {
        setState(() {
          _deliveries = [];
          _loading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao carregar entregas: ${e.message}')));
      }
    } catch (e, st) {
      print('ERRO _loadPendingDeliveries: $e\n$st');
      if (mounted) {
        setState(() {
          _deliveries = [];
          _loading = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao carregar entregas: $e')));
      }
    }
  }

  Future<int?> _insertMovimentacaoSeguro(
      Map<String, dynamic> delivery, int recebida) async {
    final Map<String, dynamic> payload = {
      'unidade_id': delivery['unidade_id'],
      'medicamento_id': delivery['id_medicamento'],
      'tipo': 'entrada',
      'quantidade_planejada': delivery['quantidade'],
      'quantidade_movimentada': recebida,
      'observacao': 'Recebimento via app - entrega ${delivery['entrega_id']}',
      'usuario_uid': supabase.auth.currentUser?.id,
    };

    try {
      print('DEBUG: inserindo movimentacao_estoque payload=$payload');
      final movRes = await supabase
          .from('movimentacoes_estoque')
          .insert(payload)
          .select()
          .maybeSingle();
      final movId = movRes == null ? null : movRes['id'] as int?;
      print('DEBUG: movimentacao criada id=$movId');
      return movId;
    } on PostgrestException catch (e, st) {
      print('ERRO _insertMovimentacaoSeguro (Postgrest): $e\n$st');
      rethrow;
    } catch (e, st) {
      print('ERRO desconhecido ao inserir movimentacao_estoque: $e\n$st');
      rethrow;
    }
  }

  Future<void> _confirmDelivery(Map<String, dynamic> delivery) async {
    final itemId = _safeInt(delivery['item_id'], -1);
    if (itemId < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Item inválido para confirmação')));
      return;
    }

    if (_processingItems.contains(itemId)) {
      print('DEBUG: item $itemId já em processamento, ignorando clique');
      return;
    }

    final qtdController = TextEditingController(
        text: (_safeInt(delivery['quantidade_recebida'],
                _safeInt(delivery['quantidade']))
            .toString()));

    FocusManager.instance.primaryFocus?.unfocus();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text('Confirmar recebimento - ${delivery['medicamento']}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Unidade: ${delivery['unidade']}',
                style: TextStyle(fontWeight: FontWeight.w500)),
            const SizedBox(height: 8),
            TextField(
              controller: qtdController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Quantidade recebida',
                  border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child:
                  const Text('Cancelar', style: TextStyle(color: Colors.red))),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: confirmColor, foregroundColor: Colors.white),
              child: const Text('Confirmar')),
        ],
      ),
    );

    if (confirmed != true) {
      print('DEBUG: confirmação cancelada pelo usuário para item $itemId');
      return;
    }

    setState(() => _processingItems.add(itemId));
    print('DEBUG: iniciando processamento para item $itemId');

    try {
      final recebida = int.tryParse(qtdController.text) ?? -1;
      if (recebida < 0) {
        throw Exception('Quantidade inválida informada: ${qtdController.text}');
      }
      print(
          'DEBUG: quantidade recebida informada = $recebida for item $itemId');

      final user = supabase.auth.currentUser;
      if (user == null) throw Exception('Usuário não autenticado');

      print('DEBUG: buscando id_funcionario para uid=${user.id}');
      final funcRes = await supabase
          .from('funcionario')
          .select('id_funcionario')
          .eq('funcionario_uid', user.id)
          .maybeSingle();
      final funcionarioId =
          funcRes == null ? null : funcRes['id_funcionario'] as int?;
      print('DEBUG: id_funcionario obtido = $funcionarioId');

      print(
          'DEBUG: atualizando itens_entrega id=$itemId quantidade_recebida=$recebida');
      final updateItemRes = await supabase
          .from('itens_entrega')
          .update({'quantidade_recebida': recebida})
          .eq('id', itemId)
          .select()
          .maybeSingle();

      if (updateItemRes == null) {
        throw Exception(
            'Falha ao atualizar item de entrega (update retornou null).');
      }
      print('DEBUG: item atualizado com sucesso: $updateItemRes');

      print(
          'DEBUG: inserindo registro_recebimento para entrega ${delivery['entrega_id']}');
      final regRes = await supabase
          .from('registro_recebimento')
          .insert({
            'entrega_id': delivery['entrega_id'],
            'item_entrega_id': itemId,
            'funcionario_uid': user.id,
            'funcionario_id': funcionarioId,
            'quantidade_planejada': delivery['quantidade'],
            'quantidade_recebida': recebida,
            'diferenca': (recebida - _safeInt(delivery['quantidade'])),
            'data_recebimento': DateTime.now().toIso8601String(),
          })
          .select()
          .maybeSingle();

      if (regRes == null) {
        throw Exception('Falha ao inserir registro_recebimento.');
      }
      print('DEBUG: registro_recebimento inserido: $regRes');

      final movimentacaoId =
          await _insertMovimentacaoSeguro(delivery, recebida);

      // --- ATUALIZA ESTOQUE ---
      try {
        final idLote = delivery['id_lote'];
        final idMed = delivery['id_medicamento'];
        final unidadeId = delivery['unidade_id'];

        if (idLote != null) {
          final estoqueExist = await supabase
              .from('estoque')
              .select()
              .eq('id_unidade', unidadeId)
              .eq('id_lote', idLote)
              .maybeSingle();

          if (estoqueExist != null) {
            final qtdAnterior = _safeInt(estoqueExist['quantidade']);
            final qtdPosterior = qtdAnterior + recebida;
            await supabase
                .from('estoque')
                .update({'quantidade': qtdPosterior}).eq(
                    'id_estoque', estoqueExist['id_estoque']);
            if (movimentacaoId != null) {
              await supabase.from('movimentacoes_estoque').update({
                'quantidade_anterior': qtdAnterior,
                'quantidade_posterior': qtdPosterior
              }).eq('id', movimentacaoId);
            }
          } else {
            final insertEst = await supabase
                .from('estoque')
                .insert({
                  'id_unidade': unidadeId,
                  'id_lote': idLote,
                  'quantidade': recebida,
                })
                .select()
                .maybeSingle();
            final qtdPosterior = _safeInt(insertEst?['quantidade'], recebida);
            if (movimentacaoId != null) {
              await supabase.from('movimentacoes_estoque').update({
                'quantidade_anterior': 0,
                'quantidade_posterior': qtdPosterior
              }).eq('id', movimentacaoId);
            }
          }
        } else if (idMed != null) {
          final estoqueExist = await supabase
              .from('estoque')
              .select()
              .eq('id_unidade', unidadeId)
              .eq('id_medicamento', idMed)
              .maybeSingle();
          if (estoqueExist != null) {
            final qtdAnterior = _safeInt(estoqueExist['quantidade']);
            final qtdPosterior = qtdAnterior + recebida;
            await supabase
                .from('estoque')
                .update({'quantidade': qtdPosterior}).eq(
                    'id_estoque', estoqueExist['id_estoque']);
            if (movimentacaoId != null) {
              await supabase.from('movimentacoes_estoque').update({
                'quantidade_anterior': qtdAnterior,
                'quantidade_posterior': qtdPosterior
              }).eq('id', movimentacaoId);
            }
          } else {
            final insertEst = await supabase
                .from('estoque')
                .insert({
                  'id_unidade': unidadeId,
                  'id_medicamento': idMed,
                  'quantidade': recebida,
                })
                .select()
                .maybeSingle();
            final qtdPosterior = _safeInt(insertEst?['quantidade'], recebida);
            if (movimentacaoId != null) {
              await supabase.from('movimentacoes_estoque').update({
                'quantidade_anterior': 0,
                'quantidade_posterior': qtdPosterior
              }).eq('id', movimentacaoId);
            }
          }
        }
      } catch (e, st) {
        print('ERRO ao atualizar estoque: $e\n$st');
      }

      // --- ATUALIZA STATUS DA ENTREGA ---
      final itensDaEntregaRes = await supabase
          .from('itens_entrega')
          .select()
          .eq('entrega_id', delivery['entrega_id']);
      final itensDaEntrega = (itensDaEntregaRes as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map<String, dynamic>))
              .toList() ??
          [];

      final todosConferidos =
          itensDaEntrega.every((it) => it['quantidade_recebida'] != null);
      final todosIguais = itensDaEntrega.every((it) =>
          _safeInt(it['quantidade_recebida'], -999) ==
          _safeInt(it['quantidade'], 0));

      String novoStatus;
      if (itensDaEntrega.isEmpty) {
        novoStatus = 'pendente';
      } else if (todosConferidos && todosIguais) {
        novoStatus = 'concluido';
      } else if (todosConferidos && !todosIguais) {
        novoStatus = 'parcial';
      } else {
        novoStatus = 'parcial';
      }

      await supabase
          .from('entregas')
          .update({'status': novoStatus}).eq('id', delivery['entrega_id']);

      if (recebida != _safeInt(delivery['quantidade'])) {
        await supabase.from('alertas_entrega').insert({
          'entrega_id': delivery['entrega_id'],
          'unidade_nome': delivery['unidade'],
          'medicamento': delivery['medicamento'],
          'quantidade_planejada': delivery['quantidade'],
          'quantidade_recebida': recebida,
          'data_entrega': delivery['data'],
          'hora_entrega': delivery['hora'],
        });

        if (mounted) {
          await showDialog(
            context: context,
            builder: (_) => AlertDialog(
              title: const Text('⚠️ Alerta de divergência'),
              content: Text(
                  'Recebido $recebida un. mas planejado ${delivery['quantidade']} un.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Ok'))
              ],
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('Recebimento confirmado com sucesso!'),
              backgroundColor: confirmColor));
        }
      }
    } on PostgrestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Erro ao confirmar recebimento: ${e.message}'),
            backgroundColor: Colors.red));
      }
    } catch (e, st) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Erro ao confirmar recebimento: $e'),
            backgroundColor: Colors.red));
      }
    } finally {
      setState(() {
        _processingItems.remove(itemId);
      });
      await _loadPendingDeliveries();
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
      // Usando o locale do ambiente para formatação
      return DateFormat('dd/MM/yyyy').format(dt);
    } catch (_) {
      return dateValue?.toString() ?? '-';
    }
  }

  // Helper para obter a cor de fundo do Card
  Color _getCardColor(Map<String, dynamic> delivery) {
    final planejado = _safeInt(delivery['quantidade']);
    final recebido = _safeInt(delivery['quantidade_recebida']);
    if (recebido > 0 && recebido < planejado) {
      return warningColor.withOpacity(0.1); // Parcial
    } else if (recebido == planejado && recebido > 0) {
      return confirmColor.withOpacity(0.1); // Concluído
    }
    return Colors.grey.shade50; // Padrão
  }

  // Widget Helper para formatar linhas de informação
  Widget _buildInfoRow(IconData icon, String label, dynamic value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: primaryColor.withOpacity(0.7)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            '$label: ${value?.toString() ?? '-'}',
            style: const TextStyle(fontSize: 13, color: Colors.black87),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Usamos o locale atual do ambiente para formatar o cabeçalho
    final currentLocale = Localizations.localeOf(context).toString();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Entregas Pendentes'),
        backgroundColor: primaryColor,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadPendingDeliveries,
            tooltip: 'Recarregar',
          )
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                // Removida a locale fixa 'pt_BR' para evitar o erro de inicialização
                'Tarefas de Conferência: ${DateFormat('dd MMMM yyyy').format(DateTime.now())}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: primaryColor,
                    ),
              ),
            ),
            const Divider(height: 1, thickness: 1),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _deliveries.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.check_circle_outline,
                                  size: 60, color: Colors.green),
                              const SizedBox(height: 12),
                              const Text('Todas as entregas foram conferidas!',
                                  style: TextStyle(fontSize: 16)),
                              const SizedBox(height: 24),
                              ElevatedButton.icon(
                                  onPressed: _loadPendingDeliveries,
                                  icon: const Icon(Icons.refresh),
                                  label: const Text('Atualizar Lista'),
                                  style: ElevatedButton.styleFrom(
                                      backgroundColor: primaryColor,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(8))))
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: _loadPendingDeliveries,
                          child: ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemBuilder: (_, idx) {
                              final d = _deliveries[idx];
                              final itemId = _safeInt(d['item_id'], -1);
                              final processing =
                                  _processingItems.contains(itemId);
                              final dataFormatada = _formatDate(d['data']);
                              final isDivergent =
                                  _safeInt(d['quantidade_recebida']) > 0 &&
                                      _safeInt(d['quantidade_recebida']) <
                                          _safeInt(d['quantidade']);
                              final isComplete =
                                  _safeInt(d['quantidade_recebida']) > 0 &&
                                      _safeInt(d['quantidade_recebida']) ==
                                          _safeInt(d['quantidade']);

                              return Card(
                                elevation: 3,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12)),
                                color: _getCardColor(d),
                                child: Padding(
                                  padding: const EdgeInsets.all(16.0),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      // 1. TÍTULO E ALERTA
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Icon(Icons.medication_liquid,
                                              color: primaryColor),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              d['medicamento'] as String,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.bold,
                                                    color: primaryColor,
                                                  ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          if (isDivergent)
                                            Tooltip(
                                              message: "Recebido Parcialmente",
                                              child: Icon(Icons.warning_amber,
                                                  color: warningColor,
                                                  size: 20),
                                            ),
                                          if (isComplete)
                                            Tooltip(
                                              message: "Conferido (Completo)",
                                              child: Icon(
                                                  Icons.check_circle_outline,
                                                  color: confirmColor,
                                                  size: 20),
                                            ),
                                        ],
                                      ),

                                      const Divider(height: 16),

                                      // 2. DETALHES DA ENTREGA (RESPONSIVIDADE EM ROW)
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          // Coluna de Informações (Unidade/Data/Hora)
                                          Expanded(
                                            flex: 3,
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                _buildInfoRow(Icons.apartment,
                                                    'Unidade', d['unidade']),
                                                const SizedBox(height: 6),
                                                _buildInfoRow(
                                                    Icons.calendar_today,
                                                    'Data',
                                                    dataFormatada),
                                                const SizedBox(height: 6),
                                                _buildInfoRow(Icons.access_time,
                                                    'Hora', d['hora']),
                                              ],
                                            ),
                                          ),

                                          // Coluna de Quantidades e Ação
                                          Expanded(
                                            flex: 2,
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.end,
                                              children: [
                                                Text(
                                                  '${_safeInt(d['quantidade_recebida'])}/${_safeInt(d['quantidade'])} un.',
                                                  style: Theme.of(context)
                                                      .textTheme
                                                      .headlineSmall
                                                      ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: isDivergent
                                                              ? warningColor
                                                              : primaryColor),
                                                ),
                                                const SizedBox(height: 10),
                                                SizedBox(
                                                  height: 40,
                                                  child: ElevatedButton.icon(
                                                    onPressed: processing ||
                                                            isComplete
                                                        ? null
                                                        : () =>
                                                            _confirmDelivery(d),
                                                    icon: processing
                                                        ? const SizedBox(
                                                            width: 18,
                                                            height: 18,
                                                            child:
                                                                CircularProgressIndicator(
                                                                    color: Colors
                                                                        .white,
                                                                    strokeWidth:
                                                                        2))
                                                        : const Icon(Icons
                                                            .check_circle_outline),
                                                    label: Text(
                                                        processing
                                                            ? 'Processando'
                                                            : (isComplete
                                                                ? 'Recebido'
                                                                : 'Receber'),
                                                        style: const TextStyle(
                                                            fontSize: 14)),
                                                    style: ElevatedButton
                                                        .styleFrom(
                                                      backgroundColor: processing
                                                          ? Colors.grey
                                                          : (isComplete
                                                              ? Colors.green
                                                                  .shade800
                                                              : confirmColor),
                                                      foregroundColor:
                                                          Colors.white,
                                                      shape:
                                                          RoundedRectangleBorder(
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          8)),
                                                      elevation: 4,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 10),
                            itemCount: _deliveries.length,
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
