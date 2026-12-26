import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';

import '../data/app_database.dart';

class PrinterManager {
  PrinterManager._();

  static final instance = PrinterManager._();
  static const _settings = MethodChannel('kopi_kita/device_settings');
  static const _savedAndroidPrinterKey = 'android_selected_printer';

  Printer? selectedPrinter;

  bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> loadSavedAndroidPrinter(AppDatabase database) async {
    if (!_isAndroid) return;
    try {
      final raw = await database.getSetting(_savedAndroidPrinterKey);
      if (raw == null || raw.isEmpty) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final url = map['url'] as String?;
      final name = map['name'] as String?;
      if (url == null || url.isEmpty || name == null || name.isEmpty) return;
      selectedPrinter = Printer(
        url: url,
        name: name,
        model: map['model'] as String?,
      );
    } catch (_) {}
  }

  Future<void> selectPrinter(Printer printer, {AppDatabase? database}) async {
    selectedPrinter = printer;
    if (!_isAndroid) return;
    if (printer.url.startsWith('usb://')) {
      try {
        await requestUsbPermission(printer.url);
      } catch (_) {}
    }
    if (database != null) {
      try {
        await database.setSetting(
          _savedAndroidPrinterKey,
          jsonEncode({
            'url': printer.url,
            'name': printer.name,
            'model': printer.model,
          }),
        );
      } catch (_) {}
    }
  }

  Future<bool> requestUsbPermission(String usbUrl) async {
    if (!_isAndroid) return false;
    final granted = await _settings.invokeMethod<bool>(
      'requestUsbPermission',
      usbUrl,
    );
    return granted == true;
  }

  Future<List<Printer>> discover() async {
    final printers = <Printer>[];
    final info = await Printing.info();
    if (info.canListPrinters) printers.addAll(await Printing.listPrinters());
    if (_isAndroid) {
      var usbCount = 0;
      try {
        final usbDevices =
            await _settings.invokeListMethod<Object?>('listUsbPrinters') ?? [];
        for (final value in usbDevices) {
          final device = Map<Object?, Object?>.from(value! as Map);
          final id = device['id'] as String;
          final hasPermission = device['hasPermission'] == true;
          printers.add(
            Printer(
              url: 'usb://$id',
              name: (device['name'] as String?)?.trim().isNotEmpty == true
                  ? device['name']! as String
                  : 'USB Printer ($id)',
              model: hasPermission
                  ? 'USB OTG ESC/POS (Siap)'
                  : 'USB OTG ESC/POS (Perlu izin USB)',
              isDefault: true,
            ),
          );
          usbCount++;
        }
      } catch (_) {}

      try {
        final devices =
            await _settings.invokeListMethod<Object?>('listBluetoothPrinters') ??
            [];
        for (final value in devices) {
          final device = Map<Object?, Object?>.from(value! as Map);
          final address = device['address'] as String;
          printers.add(
            Printer(
              url: 'bt://$address',
              name: (device['name'] as String?)?.trim().isNotEmpty == true
                  ? device['name']! as String
                  : address,
              model: 'Bluetooth ESC/POS',
            ),
          );
        }
      } catch (_) {
        // Jika printer USB OTG terdeteksi, abaikan error Bluetooth (mis. Bluetooth mati)
        if (usbCount == 0) rethrow;
      }
    }
    printers.sort((a, b) {
      if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
      return a.name.compareTo(b.name);
    });
    return printers;
  }

  Future<Printer?> choose(BuildContext context) async {
    final printer = await Printing.pickPrinter(
      context: context,
      title: 'Pilih Printer Struk',
    );
    if (printer != null) selectedPrinter = printer;
    return printer;
  }

  Future<void> openPairing(String connection) =>
      _settings.invokeMethod('openPrinterSettings', connection);

  Future<void> rawPrint({
    required String printerName,
    required String documentName,
    required Uint8List data,
  }) => _settings.invokeMethod('rawPrint', {
    'printerName': printerName,
    'documentName': documentName,
    'data': data,
  });
}
