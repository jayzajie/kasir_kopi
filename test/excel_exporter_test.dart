import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasir_kopi/services/excel_exporter.dart';

void main() {
  test(
    'ExcelExporter separates Minuman, Makanan, and Gabungan sheets accurately with IDR format',
    () {
      // Transaksi 1 (Tunai): campur Minuman (Rp 52.000) + Makanan (Rp 22.000) = Rp 74.000
      // Transaksi 2 (QRIS DANA): Minuman saja (Rp 50.000)
      // Transaksi 3 (QRIS DANA): Makanan saja (Rp 30.000)
      final rows = <Map<String, Object?>>[
        {
          'id': 1,
          'transaction_number': 'TRX-20261218-001',
          'created_at': '2026-12-18T03:15:00.000Z',
          'customer_name': 'Budi',
          'payment_method': 'Tunai',
          'total': 74000,
          'status': 2,
          'product_name': 'Es Kopi Susu Karsa',
          'product_category': 'Kopi',
          'options': 'Less Sugar',
          'note': '',
          'quantity': 2,
          'unit_price': 24000,
          'extra': 2000,
        },
        {
          'id': 1,
          'transaction_number': 'TRX-20261218-001',
          'created_at': '2026-12-18T03:15:00.000Z',
          'customer_name': 'Budi',
          'payment_method': 'Tunai',
          'total': 74000,
          'status': 2,
          'product_name': 'Croissant Butter',
          'product_category': 'Makanan',
          'options': '',
          'note': 'Hangatkan',
          'quantity': 1,
          'unit_price': 22000,
          'extra': 0,
        },
        {
          'id': 2,
          'transaction_number': 'TRX-20261218-002',
          'created_at': '2026-12-18T04:30:00.000Z',
          'customer_name': 'Sari',
          'payment_method': 'QRIS DANA',
          'total': 50000,
          'status': 3,
          'product_name': 'Matcha Latte',
          'product_category': 'Non Kopi',
          'options': 'Normal Sugar',
          'note': '',
          'quantity': 2,
          'unit_price': 25000,
          'extra': 0,
        },
        {
          'id': 3,
          'transaction_number': 'TRX-20261218-003',
          'created_at': '2026-12-18T05:00:00.000Z',
          'customer_name': 'Rani',
          'payment_method': 'QRIS DANA',
          'total': 30000,
          'status': 2,
          'product_name': 'Roti Bakar Coklat',
          'product_category': 'Makanan',
          'options': '',
          'note': '',
          'quantity': 2,
          'unit_price': 15000,
          'extra': 0,
        },
      ];

      final bytes = const ExcelExporter().buildWorkbookBytes(
        rows: rows,
        from: DateTime(2026, 12, 1),
        to: DateTime(2026, 12, 31),
        periodLabel: 'Desember 2026',
        exportedAt: DateTime(2026, 12, 18, 14, 0),
      );

      expect(bytes, isNotNull);
      final decoded = Excel.decodeBytes(bytes!);
      expect(decoded.sheets.keys.toList(), [
        'Gabungan',
        'Minuman',
        'Makanan',
        'Detail Gabungan',
        'Rekap Harian',
      ]);
      expect(decoded.sheets.containsKey('Sheet1'), isFalse);

      // 1. Sheet Gabungan KPI & totals:
      // Minuman = 52.000 + 50.000 = 102.000 (4 item)
      // Makanan = 22.000 + 30.000 = 52.000 (3 item)
      // Gabungan = 154.000 (Tunai 74.000, QRIS 80.000)
      final combined = decoded['Gabungan'];
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 3)).value,
        const IntCellValue(154000),
      );
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 4)).value,
        const IntCellValue(102000),
      );
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 5)).value,
        const IntCellValue(52000),
      );
      // Baris transaksi 1 (row 8): Minuman 52000, Makanan 22000, Total 74000
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 8)).value,
        const IntCellValue(52000),
      );
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: 8)).value,
        const IntCellValue(22000),
      );
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 8)).value,
        const IntCellValue(74000),
      );
      // Total row (row 11 = header 7 + 3 trx + 1)
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 11)).value,
        const IntCellValue(102000),
      );
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 7, rowIndex: 11)).value,
        const IntCellValue(52000),
      );
      expect(
        combined.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 11)).value,
        const IntCellValue(154000),
      );

      // 2. Sheet Minuman: Total 102.000, Tunai 52.000, QRIS 50.000, Qty 4
      final drinks = decoded['Minuman'];
      expect(
        drinks.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 3)).value,
        const IntCellValue(102000),
      );
      expect(
        drinks.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 3)).value,
        const IntCellValue(52000),
      );
      expect(
        drinks.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 4)).value,
        const IntCellValue(50000),
      );
      // Total row (header 7 + 2 drink rows + 1 = row 10)
      expect(
        drinks.cell(CellIndex.indexByColumnRow(columnIndex: 10, rowIndex: 10)).value,
        const IntCellValue(4),
      );
      expect(
        drinks.cell(CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 10)).value,
        const IntCellValue(102000),
      );
      expect(
        drinks
            .cell(CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 10))
            .cellStyle
            ?.numberFormat
            .formatCode,
        contains('Rp '),
      );

      // 3. Sheet Makanan: Total 52.000, Tunai 22.000, QRIS 30.000, Qty 3
      final food = decoded['Makanan'];
      expect(
        food.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 3)).value,
        const IntCellValue(52000),
      );
      expect(
        food.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 3)).value,
        const IntCellValue(22000),
      );
      expect(
        food.cell(CellIndex.indexByColumnRow(columnIndex: 8, rowIndex: 4)).value,
        const IntCellValue(30000),
      );
      expect(
        food.cell(CellIndex.indexByColumnRow(columnIndex: 10, rowIndex: 10)).value,
        const IntCellValue(3),
      );
      expect(
        food.cell(CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 10)).value,
        const IntCellValue(52000),
      );

      // 4. Sheet Detail Gabungan: 4 items total, qty 7, subtotal 154.000
      final detail = decoded['Detail Gabungan'];
      expect(
        detail.cell(CellIndex.indexByColumnRow(columnIndex: 11, rowIndex: 8)).value,
        const IntCellValue(7),
      );
      expect(
        detail.cell(CellIndex.indexByColumnRow(columnIndex: 14, rowIndex: 8)).value,
        const IntCellValue(154000),
      );

      // 5. Sheet Rekap Harian: 1 hari, 3 trx, Minuman 102.000, Makanan 52.000, Total 154.000
      final daily = decoded['Rekap Harian'];
      expect(
        daily.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: 5)).value,
        const IntCellValue(3),
      );
      expect(
        daily.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 5)).value,
        const IntCellValue(102000),
      );
      expect(
        daily.cell(CellIndex.indexByColumnRow(columnIndex: 4, rowIndex: 5)).value,
        const IntCellValue(52000),
      );
      expect(
        daily.cell(CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: 5)).value,
        const IntCellValue(154000),
      );
    },
  );

  test('ExcelExporter handles periods with no Makanan gracefully', () {
    final rows = <Map<String, Object?>>[
      {
        'id': 1,
        'transaction_number': 'TRX-001',
        'created_at': '2026-12-18T03:15:00.000Z',
        'customer_name': 'Andi',
        'payment_method': 'Tunai',
        'total': 18000,
        'status': 2,
        'product_name': 'Americano',
        'product_category': 'Kopi',
        'options': '',
        'note': '',
        'quantity': 1,
        'unit_price': 18000,
        'extra': 0,
      },
    ];
    final bytes = const ExcelExporter().buildWorkbookBytes(
      rows: rows,
      from: DateTime(2026, 12, 18),
      to: DateTime(2026, 12, 18),
      periodLabel: '18 Des 2026',
    );
    expect(bytes, isNotNull);
    final decoded = Excel.decodeBytes(bytes!);
    final food = decoded['Makanan'];
    // Empty row at row 8, TOTAL MAKANAN Rp 0 at row 9
    expect(
      food.cell(CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: 9)).value,
      const IntCellValue(0),
    );
  });

  test('ExcelExporter builds 300 mixed rows quickly', () {
    final rows = List<Map<String, Object?>>.generate(
      300,
      (i) => {
        'id': i + 1,
        'transaction_number':
            'TRX-20261215-${(i + 1).toString().padLeft(4, '0')}',
        'created_at':
            DateTime(2026, 12, 1 + (i % 28), 10, i % 60).toIso8601String(),
        'customer_name': 'Pelanggan $i',
        'payment_method': i.isEven ? 'Tunai' : 'QRIS DANA',
        'total': 28000,
        'status': 2,
        'product_name': i % 3 == 0 ? 'Croissant' : 'Es Kopi Susu Karsa',
        'product_category': i % 3 == 0 ? 'Makanan' : 'Kopi',
        'options': 'Normal Sugar',
        'note': '',
        'quantity': 1,
        'unit_price': 28000,
        'extra': 0,
      },
    );

    final sw = Stopwatch()..start();
    final bytes = const ExcelExporter().buildWorkbookBytes(
      rows: rows,
      from: DateTime(2026, 12, 1),
      to: DateTime(2026, 12, 31),
      periodLabel: 'Desember 2026',
    );
    sw.stop();

    expect(bytes, isNotNull);
    expect(sw.elapsedMilliseconds, lessThan(5000));
  });
}
