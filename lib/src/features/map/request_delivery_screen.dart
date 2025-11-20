import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class RequestDeliveryScreen extends StatefulWidget {
  final int unidadeId;
  final String nomeUnidade;

  const RequestDeliveryScreen({
    super.key,
    required this.unidadeId,
    required this.nomeUnidade,
  });

  @override
  State<RequestDeliveryScreen> createState() => _RequestDeliveryScreenState();
}

class _RequestDeliveryScreenState extends State<RequestDeliveryScreen> {
  final _dateController = TextEditingController();
  final _timeController = TextEditingController();
  final List<Map<String, dynamic>> _medicamentos = [];
  bool _saving = false;

  @override
  void dispose() {
    _dateController.dispose();
    _timeController.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    DateTime? picked = await showDatePicker(
        context: context,
        initialDate: DateTime.now(),
        firstDate: DateTime.now(),
        lastDate: DateTime.now().add(const Duration(days: 365)),
        locale: const Locale('pt', 'BR')); // Definindo o local para português
    if (picked != null) {
      setState(
          () => _dateController.text = DateFormat('dd/MM/yyyy').format(picked));
      // Tenta definir a hora automaticamente se o campo estiver vazio
      if (_timeController.text.isEmpty) {
        _selectTime();
      }
    }
  }

  Future<void> _selectTime() async {
    TimeOfDay? picked =
        await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (picked != null) {
      // Formato HH:mm, garantindo zero à esquerda se necessário
      final hour = picked.hour.toString().padLeft(2, '0');
      final minute = picked.minute.toString().padLeft(2, '0');
      setState(() => _timeController.text = '$hour:$minute');
    }
  }

  void _addMedicamento() {
    showDialog(
      context: context,
      builder: (context) {
        final nomeController = TextEditingController();
        final qtdController = TextEditingController();
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Text('Adicionar Medicamento',
              style: TextStyle(fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: nomeController,
                  decoration: const InputDecoration(
                    labelText: 'Nome do Medicamento',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.medical_services_outlined),
                  )),
              const SizedBox(height: 16),
              TextField(
                  controller: qtdController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Quantidade Planejada',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.numbers),
                  )),
            ],
          ),
          actionsAlignment: MainAxisAlignment.spaceBetween,
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar',
                    style: TextStyle(color: Colors.red))),
            ElevatedButton(
              onPressed: () {
                final nome = nomeController.text.trim();
                final qtd = int.tryParse(qtdController.text.trim()) ?? 0;
                if (nome.isEmpty || qtd <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content:
                          Text('Nome e quantidade válidos são requeridos')));
                  return;
                }
                setState(
                    () => _medicamentos.add({'nome': nome, 'quantidade': qtd}));
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              child: const Text('Adicionar'),
            ),
          ],
        );
      },
    );
  }

  void _removeMedicamento(int index) {
    setState(() => _medicamentos.removeAt(index));
  }

  Future<void> _submitRequest() async {
    if (_dateController.text.isEmpty ||
        _timeController.text.isEmpty ||
        _medicamentos.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Preencha data, hora e adicione ao menos um medicamento')));
      return;
    }

    setState(() => _saving = true);
    final supabase = Supabase.instance.client;

    try {
      final datePart = _dateController.text;
      final timePart = _timeController.text;

      final parsedDate = DateFormat('dd/MM/yyyy').parse(datePart);
      final sqlDate = DateFormat('yyyy-MM-dd').format(parsedDate);

      final horaStr = timePart;

      final entregaInserted = await supabase
          .from('entregas')
          .insert({
            'id_unidade': widget.unidadeId,
            'unidade_nome': widget.nomeUnidade,
            'data_entrega': sqlDate,
            'hora_entrega': horaStr,
            'status': 'pendente',
          })
          .select()
          .single();

      final entregaId = entregaInserted['id'];

      final batchItems = _medicamentos.map((m) {
        return {
          'entrega_id': entregaId,
          'id_medicamento': m['id_medicamento'] ?? null,
          'medicamento': m['nome'],
          'quantidade': m['quantidade'],
          'quantidade_recebida': null,
        };
      }).toList();

      if (batchItems.isNotEmpty)
        await supabase.from('itens_entrega').insert(batchItems);

      final result = {
        'id': entregaId,
        'id_unidade': widget.unidadeId,
        'unidade_nome': widget.nomeUnidade,
        'data_entrega': sqlDate,
        'hora_entrega': horaStr,
        'status': 'pendente',
        'itens': batchItems,
      };

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('✅ Entrega agendada com sucesso')));
      Navigator.pop(context, result);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Erro ao salvar: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Para melhor responsividade em telas grandes (tablet/desktop)
    final isLargeScreen = MediaQuery.of(context).size.width > 600;

    return Scaffold(
        appBar: AppBar(
          title: const Text('Agendar Nova Entrega'),
          backgroundColor: Theme.of(context).colorScheme.primary,
          foregroundColor: Colors.white,
        ),
        body: SingleChildScrollView(
          // CORREÇÃO: Remove 'const' para permitir padding dinâmico
          padding: EdgeInsets.all(isLargeScreen ? 32.0 : 16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. DADOS DA UNIDADE
              Card(
                elevation: 4,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                child: ListTile(
                  leading: Icon(Icons.local_hospital,
                      color: Theme.of(context).colorScheme.secondary, size: 36),
                  title: Text(widget.nomeUnidade,
                      style: Theme.of(context)
                          .textTheme
                          .titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  subtitle: const Text('Local de destino para a entrega.'),
                ),
              ),

              const SizedBox(height: 24),
              Text('📅 Data e Hora da Entrega',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600)),
              const Divider(),

              // 2. SELEÇÃO DE DATA E HORA
              Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: _selectDate,
                      child: AbsorbPointer(
                        child: TextField(
                            controller: _dateController,
                            readOnly: true,
                            decoration: InputDecoration(
                              labelText: 'Data',
                              hintText: 'Selecione a data',
                              border: const OutlineInputBorder(),
                              suffixIcon: Icon(Icons.calendar_today,
                                  color: Theme.of(context).colorScheme.primary),
                            )),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: GestureDetector(
                      onTap: _selectTime,
                      child: AbsorbPointer(
                        child: TextField(
                            controller: _timeController,
                            readOnly: true,
                            decoration: InputDecoration(
                              labelText: 'Hora',
                              hintText: 'Selecione o horário',
                              border: const OutlineInputBorder(),
                              suffixIcon: Icon(Icons.access_time,
                                  color: Theme.of(context).colorScheme.primary),
                            )),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 32),
              Text('💊 Medicamentos Solicitados',
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600)),
              const Divider(),

              // 3. BOTÃO DE ADICIONAR
              Center(
                child: ElevatedButton.icon(
                    onPressed: _addMedicamento,
                    icon: const Icon(Icons.add_circle),
                    label: const Text('Adicionar Medicamento'),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                      backgroundColor: Theme.of(context).colorScheme.secondary,
                      foregroundColor: Colors.white,
                    )),
              ),

              const SizedBox(height: 16),

              // 4. LISTA DE MEDICAMENTOS
              _medicamentos.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24.0),
                      child: Center(
                          child:
                              Text('Nenhum medicamento na lista de entrega.')),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _medicamentos.length,
                      itemBuilder: (context, index) {
                        final med = _medicamentos[index];
                        return Card(
                          margin: const EdgeInsets.symmetric(vertical: 6),
                          elevation: 2,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                          child: ListTile(
                              leading: CircleAvatar(
                                  backgroundColor: Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withOpacity(0.1),
                                  child: Icon(Icons.medication_liquid,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary)),
                              title: Text(med['nome'],
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              subtitle:
                                  Text('Quantidade: ${med['quantidade']} un.'),
                              trailing: IconButton(
                                  tooltip: 'Remover medicamento',
                                  icon: const Icon(Icons.delete_forever,
                                      color: Colors.red),
                                  onPressed: () => _removeMedicamento(index))),
                        );
                      },
                    ),

              // Espaço no final para o botão fixo não cobrir a lista
              const SizedBox(height: 100),
            ],
          ),
        ),

        // 5. BOTÃO DE SUBMISSÃO (Fixed na parte inferior)
        bottomNavigationBar: Container(
          // CORREÇÃO: Remove 'const'
          padding: EdgeInsets.all(isLargeScreen ? 32.0 : 16.0),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.1),
                blurRadius: 10,
                offset: const Offset(0, -5),
              ),
            ],
          ),
          child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                  onPressed: _saving ? null : _submitRequest,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.check_circle),
                  label:
                      Text(_saving ? 'Salvando...' : 'Confirmar Agendamento'),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: Colors.green, // Cor de confirmação
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    elevation: 5,
                  ))),
        ));
  }
}
