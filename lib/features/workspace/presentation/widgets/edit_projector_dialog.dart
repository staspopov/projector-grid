import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/projector_node.dart';

class EditProjectorDialog extends StatefulWidget {
  final ProjectorNode node;
  final Set<String> existingIps;
  final Function(
    String ip,
    int port,
    String login,
    String password,
    ProjectorBrand brand,
  )
  onSave;

  const EditProjectorDialog({
    super.key,
    required this.node,
    required this.existingIps,
    required this.onSave,
  });

  @override
  State<EditProjectorDialog> createState() => _EditProjectorDialogState();
}

class _EditProjectorDialogState extends State<EditProjectorDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _ipController;
  late TextEditingController _portController;
  late TextEditingController _loginController;
  late TextEditingController _passwordController;
  late ProjectorBrand _brand;

  final _ipRegex = RegExp(
    r"^(?:(?:25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(?:25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$",
  );

  @override
  void initState() {
    super.initState();
    _ipController = TextEditingController(text: widget.node.ipAddress);
    _portController = TextEditingController(text: widget.node.port.toString());
    _loginController = TextEditingController(text: widget.node.login);
    _passwordController = TextEditingController(text: widget.node.password);
    _brand = widget.node.brand;
  }

  @override
  void dispose() {
    _ipController.dispose();
    _portController.dispose();
    _loginController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      widget.onSave(
        _ipController.text,
        int.tryParse(_portController.text) ?? widget.node.port,
        _loginController.text,
        _passwordController.text,
        _brand,
      );
      Navigator.of(context).pop();
    }
  }

  void _setBrand(ProjectorBrand brand) {
    setState(() {
      _brand = brand;
      if (_portController.text == '1024' || _portController.text == '80') {
        _portController.text = brand == ProjectorBrand.christie ? '80' : '1024';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    InputDecoration dec(String label) => InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      labelStyle: TextStyle(color: cs.onSurfaceVariant.withValues(alpha: 0.5)),
      floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) {
        if (states.contains(WidgetState.error)) {
          return TextStyle(color: cs.error);
        }
        return TextStyle(color: cs.primary);
      }),
    );
    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Title bar ───────────────────────────────────────────────
              Container(
                width: double.infinity,
                color: theme.colorScheme.surfaceContainerHigh,
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                child: Text(
                  'Edit Projector',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              const Divider(height: 1),
              // ── Content ─────────────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextFormField(
                      controller: _ipController,
                      decoration: dec('IP Address'),
                      validator: (val) {
                        if (val == null || val.isEmpty) {
                          return 'IP Address is required';
                        }
                        if (!_ipRegex.hasMatch(val)) {
                          return 'Invalid IP Address format';
                        }
                        if (widget.existingIps.contains(val)) {
                          return 'This IP address is already in use';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    SegmentedButton<ProjectorBrand>(
                      segments: const [
                        ButtonSegment(
                          value: ProjectorBrand.panasonic,
                          label: Text('Panasonic'),
                        ),
                        ButtonSegment(
                          value: ProjectorBrand.christie,
                          label: Text('Christie'),
                        ),
                      ],
                      selected: {_brand},
                      showSelectedIcon: false,
                      onSelectionChanged: (set) => _setBrand(set.first),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _portController,
                      decoration: dec('Port'),
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      validator: (val) {
                        if (val == null || val.isEmpty) return 'Port required';
                        final p = int.tryParse(val);
                        if (p == null || p < 1 || p > 65535) {
                          return 'Invalid port (1-65535)';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _loginController,
                      decoration: dec('Login'),
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _passwordController,
                      decoration: dec('Password'),
                    ),
                    const SizedBox(height: 32),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 16),
                        FilledButton(
                          onPressed: _submit,
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
