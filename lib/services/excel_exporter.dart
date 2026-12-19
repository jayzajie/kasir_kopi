import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:file_selector/file_selector.dart'
    show XTypeGroup, getSaveLocation;
import 'package:flutter/material.dart' hide Border, BorderStyle;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class ExcelExporter {
  const ExcelExporter();

  /// Format mata uang Rupiah (IDR) dengan pemisah ribuan.
  /// Menggunakan angka numerik asli agar tetap bisa dihitung (SUM/AVERAGE) di Excel.
  static final NumFormat idrNumFormat = NumFormat.custom(
    formatCode: '"Rp "#,##0;-"Rp "#,##0;"Rp "0',
  );

  static const NumFormat countNumFormat = NumFormat.standard_3; // #,##0

  static final ExcelColor _brandBrown = ExcelColor.fromHexString('#4B2A17');
  static final ExcelColor _drinkHeaderBg = ExcelColor.fromHexString('#3B4D61');
  static final ExcelColor _foodHeaderBg = ExcelColor.fromHexString('#7C3D12');
  static final ExcelColor _tableHeaderBg = ExcelColor.fromHexString('#5D341C');
  static final ExcelColor _subtitleBg = ExcelColor.fromHexString('#F5ECE4');
  static final ExcelColor _kpiLabelBg = ExcelColor.fromHexString('#EFE3D8');
  static final ExcelColor _kpiValueBg = ExcelColor.fromHexString('#FFFDFB');
  static final ExcelColor _zebraBg = ExcelColor.fromHexString('#FAF6F2');
  static final ExcelColor _white = ExcelColor.fromHexString('#FFFFFF');
  static final ExcelColor _totalBg = ExcelColor.fromHexString('#EADCD0');
  static final ExcelColor _darkText = ExcelColor.fromHexString('#2D180C');
  static final ExcelColor _borderHex = ExcelColor.fromHexString('#D7CCC8');
  static final ExcelColor _greenText = ExcelColor.fromHexString('#1B5E20');
  static final ExcelColor _amberText = ExcelColor.fromHexString('#B45309');
  static final ExcelColor _drinkAccentText = ExcelColor.fromHexString('#1D4ED8');
  static final ExcelColor _foodAccentText = ExcelColor.fromHexString('#9A3412');

  static final Border _thinBorder = Border(
    borderStyle: BorderStyle.Thin,
    borderColorHex: _borderHex,
  );
  static final Border _headerBorder = Border(
    borderStyle: BorderStyle.Thin,
    borderColorHex: _brandBrown,
  );
  static final Border _totalTopBorder = Border(
    borderStyle: BorderStyle.Thin,
    borderColorHex: _brandBrown,
  );
  static final Border _totalBottomBorder = Border(
    borderStyle: BorderStyle.Double,
    borderColorHex: _brandBrown,
  );

  /// Menentukan apakah kategori produk termasuk grup **Makanan** (sisanya **Minuman**).
  static bool isFoodCategory(String? category) {
    final c = (category ?? '').trim().toLowerCase();
    if (c.isEmpty) return false;
    return c.contains('makanan') ||
        c.contains('food') ||
        c.contains('snack') ||
        c.contains('cemilan') ||
        c.contains('camilan') ||
        c.contains('pastry') ||
        c.contains('bakery') ||
        c.contains('roti') ||
        c.contains('kue') ||
        c.contains('cake');
  }

  /// Bangun bytes file .xlsx dengan sheet terpisah:
  /// 1. Gabungan (Ringkasan pembagian Minuman + Makanan & daftar transaksi)
  /// 2. Minuman (Khusus omzet & detail penjualan Minuman)
  /// 3. Makanan (Khusus omzet & detail penjualan Makanan)
  /// 4. Detail Gabungan (Seluruh item Minuman + Makanan)
  /// 5. Rekap Harian (Omzet harian Minuman, Makanan, Gabungan, Tunai, QRIS)
  Uint8List? buildWorkbookBytes({
    required List<Map<String, Object?>> rows,
    required DateTime from,
    required DateTime to,
    required String periodLabel,
    DateTime? exportedAt,
  }) {
    final excel = Excel.createExcel();
    final now = (exportedAt ?? DateTime.now()).toLocal();
    final exportedLabel =
        '${_pad(now.day)}/${_pad(now.month)}/${now.year} ${_pad(now.hour)}:${_pad(now.minute)}';
    final subtitleText =
        'Periode: $periodLabel   |   Diekspor: $exportedLabel   |   Mata Uang: IDR (Rp)';

    // Pisahkan item ke grup Minuman & Makanan, dan hitung agregasi per transaksi & harian
    final drinkItems = <Map<String, Object?>>[];
    final foodItems = <Map<String, Object?>>[];
    final txOrder = <int>[];
    final txStats = <int, _TxStat>{};
    final dailyMap = <String, _DailyStat>{};

    int drinkRevenue = 0;
    int drinkCashRevenue = 0;
    int drinkNonCashRevenue = 0;
    int drinkQty = 0;
    final drinkTxIds = <int>{};

    int foodRevenue = 0;
    int foodCashRevenue = 0;
    int foodNonCashRevenue = 0;
    int foodQty = 0;
    final foodTxIds = <int>{};

    int totalCashCount = 0;
    int totalNonCashCount = 0;

    for (final row in rows) {
      final id = row['id'] as int;
      final dt = DateTime.parse(row['created_at'] as String).toLocal();
      final dayKey = '${dt.year}-${_pad(dt.month)}-${_pad(dt.day)}';
      final method = (row['payment_method'] as String?) ?? '';
      final isCash = _isCashMethod(method);
      final category = (row['product_category'] as String?) ?? 'Kopi';
      final isFood = isFoodCategory(category);
      final unitPrice = (row['unit_price'] as int?) ?? 0;
      final extra = (row['extra'] as int?) ?? 0;
      final qty = (row['quantity'] as int?) ?? 0;
      final subtotal = (unitPrice + extra) * qty;

      final txStat = txStats.putIfAbsent(id, () {
        txOrder.add(id);
        if (isCash) {
          totalCashCount++;
        } else {
          totalNonCashCount++;
        }
        return _TxStat(
          row: row,
          dt: dt,
          isCash: isCash,
        );
      });

      final dailyStat = dailyMap.putIfAbsent(dayKey, _DailyStat.new);
      if (dailyStat.seenTxIds.add(id)) {
        dailyStat.txCount++;
      }

      if (isFood) {
        foodItems.add(row);
        foodQty += qty;
        foodRevenue += subtotal;
        foodTxIds.add(id);
        txStat.foodTotal += subtotal;
        dailyStat.foodRevenue += subtotal;
        if (isCash) {
          foodCashRevenue += subtotal;
          dailyStat.cashRevenue += subtotal;
        } else {
          foodNonCashRevenue += subtotal;
          dailyStat.nonCashRevenue += subtotal;
        }
      } else {
        drinkItems.add(row);
        drinkQty += qty;
        drinkRevenue += subtotal;
        drinkTxIds.add(id);
        txStat.drinkTotal += subtotal;
        dailyStat.drinkRevenue += subtotal;
        if (isCash) {
          drinkCashRevenue += subtotal;
          dailyStat.cashRevenue += subtotal;
        } else {
          drinkNonCashRevenue += subtotal;
          dailyStat.nonCashRevenue += subtotal;
        }
      }
      dailyStat.revenue += subtotal;
    }

    final combinedRevenue = drinkRevenue + foodRevenue;
    final combinedCashRevenue = drinkCashRevenue + foodCashRevenue;
    final combinedNonCashRevenue = drinkNonCashRevenue + foodNonCashRevenue;

    // ── Sheet 1: Gabungan (Minuman + Makanan) ─────────────────────────────────
    final combined = excel['Gabungan'];
    excel.setDefaultSheet('Gabungan');
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    _addTitleBanner(
      combined,
      title: 'KEDAI KOPI KARSA.CO — LAPORAN GABUNGAN (MINUMAN + MAKANAN)',
      subtitle: subtitleText,
      columnCount: 10,
      bannerColor: _brandBrown,
    );

    // Blok KPI Pembagian Hasil (baris 3..6)
    _writeKpiPair(
      combined,
      rowIndex: 3,
      labelStartCol: 0,
      labelEndCol: 2,
      valueCol: 3,
      label: 'Total Omzet Gabungan (IDR)',
      value: combinedRevenue,
      isCurrency: true,
      highlightColor: _greenText,
    );
    _writeKpiPair(
      combined,
      rowIndex: 4,
      labelStartCol: 0,
      labelEndCol: 2,
      valueCol: 3,
      label: 'Total Omzet Minuman ($drinkQty item)',
      value: drinkRevenue,
      isCurrency: true,
      highlightColor: _drinkAccentText,
    );
    _writeKpiPair(
      combined,
      rowIndex: 5,
      labelStartCol: 0,
      labelEndCol: 2,
      valueCol: 3,
      label: 'Total Omzet Makanan ($foodQty item)',
      value: foodRevenue,
      isCurrency: true,
      highlightColor: _foodAccentText,
    );

    _writeKpiPair(
      combined,
      rowIndex: 3,
      labelStartCol: 5,
      labelEndCol: 7,
      valueCol: 8,
      label: 'Total Transaksi',
      value: txOrder.length,
      isCurrency: false,
    );
    _writeKpiPair(
      combined,
      rowIndex: 4,
      labelStartCol: 5,
      labelEndCol: 7,
      valueCol: 8,
      label: 'Tunai Gabungan ($totalCashCount trx)',
      value: combinedCashRevenue,
      isCurrency: true,
    );
    _writeKpiPair(
      combined,
      rowIndex: 5,
      labelStartCol: 5,
      labelEndCol: 7,
      valueCol: 8,
      label: 'QRIS / Non-Tunai Gabungan ($totalNonCashCount trx)',
      value: combinedNonCashRevenue,
      isCurrency: true,
    );
    combined.setRowHeight(6, 10);

    const combinedHeaderRow = 7;
    _addTableHeaderRow(
      combined,
      rowIndex: combinedHeaderRow,
      headers: const [
        'No',
        'No. Transaksi',
        'Tanggal',
        'Jam',
        'Nama Pelanggan',
        'Metode Bayar',
        'Minuman (Rp)',
        'Makanan (Rp)',
        'Total (Rp)',
        'Status',
      ],
      headerBg: _tableHeaderBg,
      rightAlignedCols: const {6, 7, 8},
      leftAlignedCols: const {1, 4},
    );

    int combinedRow = combinedHeaderRow + 1;
    for (int i = 0; i < txOrder.length; i++) {
      final stat = txStats[txOrder[i]]!;
      final row = stat.row;
      final status = (row['status'] as int?) ?? 0;
      final txTotal = stat.drinkTotal + stat.foodTotal;

      _writeDataRow(
        combined,
        rowIndex: combinedRow,
        values: [
          i + 1,
          row['transaction_number'] as String,
          '${_pad(stat.dt.day)}/${_pad(stat.dt.month)}/${stat.dt.year}',
          '${_pad(stat.dt.hour)}:${_pad(stat.dt.minute)}',
          row['customer_name'] as String,
          row['payment_method'] as String,
          stat.drinkTotal,
          stat.foodTotal,
          txTotal,
          _statusLabel(status),
        ],
        zebra: i.isOdd,
        currencyCols: const {6, 7, 8},
        centerCols: const {0, 2, 3, 5, 9},
        intCountCols: const {0},
        statusCol: 9,
        statusCode: status,
      );
      combinedRow++;
    }

    if (txOrder.isNotEmpty) {
      _writeTotalRow(
        combined,
        rowIndex: combinedRow,
        values: [
          '',
          'TOTAL GABUNGAN',
          '',
          '',
          '',
          '${txOrder.length} transaksi',
          drinkRevenue,
          foodRevenue,
          combinedRevenue,
          '',
        ],
        currencyCols: const {6, 7, 8},
        centerCols: const {5},
      );
    }

    _setColumnWidths(combined, const [
      6.0, // No
      22.0, // No. Transaksi
      14.0, // Tanggal
      10.0, // Jam
      21.0, // Nama Pelanggan
      18.0, // Metode Bayar
      19.0, // Minuman (Rp)
      19.0, // Makanan (Rp)
      20.0, // Total (Rp)
      13.0, // Status
    ]);

    // ── Sheet 2: Minuman ──────────────────────────────────────────────────────
    _buildCategorySheet(
      excel,
      sheetName: 'Minuman',
      title: 'KEDAI KOPI KARSA.CO — LAPORAN KHUSUS MINUMAN',
      subtitle: subtitleText,
      bannerColor: _drinkHeaderBg,
      headerBg: _drinkHeaderBg,
      highlightColor: _drinkAccentText,
      items: drinkItems,
      txCount: drinkTxIds.length,
      totalQty: drinkQty,
      totalRevenue: drinkRevenue,
      cashRevenue: drinkCashRevenue,
      nonCashRevenue: drinkNonCashRevenue,
      emptyMessage: 'Tidak ada penjualan minuman pada periode ini.',
      totalLabel: 'TOTAL MINUMAN',
    );

    // ── Sheet 3: Makanan ──────────────────────────────────────────────────────
    _buildCategorySheet(
      excel,
      sheetName: 'Makanan',
      title: 'KEDAI KOPI KARSA.CO — LAPORAN KHUSUS MAKANAN',
      subtitle: subtitleText,
      bannerColor: _foodHeaderBg,
      headerBg: _foodHeaderBg,
      highlightColor: _foodAccentText,
      items: foodItems,
      txCount: foodTxIds.length,
      totalQty: foodQty,
      totalRevenue: foodRevenue,
      cashRevenue: foodCashRevenue,
      nonCashRevenue: foodNonCashRevenue,
      emptyMessage: 'Tidak ada penjualan makanan pada periode ini.',
      totalLabel: 'TOTAL MAKANAN',
    );

    // ── Sheet 4: Detail Gabungan ──────────────────────────────────────────────
    final detail = excel['Detail Gabungan'];
    _addTitleBanner(
      detail,
      title: 'KEDAI KOPI KARSA.CO — DETAIL ITEM GABUNGAN (MINUMAN + MAKANAN)',
      subtitle: subtitleText,
      columnCount: 15,
      bannerColor: _brandBrown,
    );

    const detailHeaderRow = 3;
    _addTableHeaderRow(
      detail,
      rowIndex: detailHeaderRow,
      headers: const [
        'No',
        'No. Transaksi',
        'Tanggal',
        'Jam',
        'Nama Pelanggan',
        'Metode Bayar',
        'Grup',
        'Kategori',
        'Produk',
        'Kustomisasi',
        'Catatan',
        'Qty',
        'Harga Satuan (Rp)',
        'Tambahan (Rp)',
        'Subtotal (Rp)',
      ],
      headerBg: _tableHeaderBg,
      rightAlignedCols: const {12, 13, 14},
      leftAlignedCols: const {1, 4, 8, 9, 10},
    );

    int detailRow = detailHeaderRow + 1;
    int detailTotalQty = 0;
    int detailTotalSubtotal = 0;
    for (int i = 0; i < rows.length; i++) {
      final row = rows[i];
      final dt = DateTime.parse(row['created_at'] as String).toLocal();
      final category = (row['product_category'] as String?) ?? 'Kopi';
      final isFood = isFoodCategory(category);
      final unitPrice = (row['unit_price'] as int?) ?? 0;
      final extra = (row['extra'] as int?) ?? 0;
      final qty = (row['quantity'] as int?) ?? 0;
      final subtotal = (unitPrice + extra) * qty;
      detailTotalQty += qty;
      detailTotalSubtotal += subtotal;

      _writeDataRow(
        detail,
        rowIndex: detailRow,
        values: [
          i + 1,
          row['transaction_number'] as String,
          '${_pad(dt.day)}/${_pad(dt.month)}/${dt.year}',
          '${_pad(dt.hour)}:${_pad(dt.minute)}',
          row['customer_name'] as String,
          row['payment_method'] as String,
          isFood ? 'Makanan' : 'Minuman',
          category,
          row['product_name'] as String,
          (row['options'] as String?) ?? '',
          (row['note'] as String?) ?? '',
          qty,
          unitPrice,
          extra,
          subtotal,
        ],
        zebra: i.isOdd,
        currencyCols: const {12, 13, 14},
        centerCols: const {0, 2, 3, 5, 6, 7, 11},
        intCountCols: const {0, 11},
        groupCol: 6,
        isFoodRow: isFood,
      );
      detailRow++;
    }

    if (rows.isNotEmpty) {
      _writeTotalRow(
        detail,
        rowIndex: detailRow,
        values: [
          '',
          'TOTAL GABUNGAN',
          '',
          '',
          '',
          '',
          '',
          '',
          '${rows.length} baris item',
          '',
          '',
          detailTotalQty,
          '',
          '',
          detailTotalSubtotal,
        ],
        currencyCols: const {14},
        centerCols: const {11},
        intCountCols: const {11},
      );
    }

    _setColumnWidths(detail, const [
      6.0, // No
      22.0, // No. Transaksi
      14.0, // Tanggal
      10.0, // Jam
      20.0, // Nama Pelanggan
      16.0, // Metode Bayar
      12.0, // Grup
      13.0, // Kategori
      24.0, // Produk
      22.0, // Kustomisasi
      18.0, // Catatan
      8.0, // Qty
      19.0, // Harga Satuan (Rp)
      17.0, // Tambahan (Rp)
      20.0, // Subtotal (Rp)
    ]);

    // ── Sheet 5: Rekap Harian ─────────────────────────────────────────────────
    final daily = excel['Rekap Harian'];
    _addTitleBanner(
      daily,
      title: 'KEDAI KOPI KARSA.CO — REKAP OMZET HARIAN (MINUMAN & MAKANAN)',
      subtitle: subtitleText,
      columnCount: 8,
      bannerColor: _brandBrown,
    );

    const dailyHeaderRow = 3;
    _addTableHeaderRow(
      daily,
      rowIndex: dailyHeaderRow,
      headers: const [
        'No',
        'Tanggal',
        'Jumlah Transaksi',
        'Omzet Minuman (Rp)',
        'Omzet Makanan (Rp)',
        'Total Omzet (Rp)',
        'Tunai (Rp)',
        'QRIS / Non-Tunai (Rp)',
      ],
      headerBg: _tableHeaderBg,
      rightAlignedCols: const {3, 4, 5, 6, 7},
    );

    int dailyRow = dailyHeaderRow + 1;
    int totalTrx = 0;
    int totalDrinkDaily = 0;
    int totalFoodDaily = 0;
    int totalRev = 0;
    int totalCashDaily = 0;
    int totalNonCashDaily = 0;
    final sortedDays = dailyMap.keys.toList()..sort();

    for (int i = 0; i < sortedDays.length; i++) {
      final day = sortedDays[i];
      final stat = dailyMap[day]!;
      final parts = day.split('-');

      _writeDataRow(
        daily,
        rowIndex: dailyRow,
        values: [
          i + 1,
          '${parts[2]}/${parts[1]}/${parts[0]}',
          stat.txCount,
          stat.drinkRevenue,
          stat.foodRevenue,
          stat.revenue,
          stat.cashRevenue,
          stat.nonCashRevenue,
        ],
        zebra: i.isOdd,
        currencyCols: const {3, 4, 5, 6, 7},
        centerCols: const {0, 1, 2},
        intCountCols: const {0, 2},
      );
      dailyRow++;
      totalTrx += stat.txCount;
      totalDrinkDaily += stat.drinkRevenue;
      totalFoodDaily += stat.foodRevenue;
      totalRev += stat.revenue;
      totalCashDaily += stat.cashRevenue;
      totalNonCashDaily += stat.nonCashRevenue;
    }

    if (sortedDays.isNotEmpty) {
      _writeTotalRow(
        daily,
        rowIndex: dailyRow,
        values: [
          '',
          'TOTAL',
          totalTrx,
          totalDrinkDaily,
          totalFoodDaily,
          totalRev,
          totalCashDaily,
          totalNonCashDaily,
        ],
        currencyCols: const {3, 4, 5, 6, 7},
        centerCols: const {1, 2},
        intCountCols: const {2},
      );
    }

    _setColumnWidths(daily, const [
      6.0, // No
      15.0, // Tanggal
      18.0, // Jumlah Transaksi
      21.0, // Omzet Minuman (Rp)
      21.0, // Omzet Makanan (Rp)
      21.0, // Total Omzet (Rp)
      19.0, // Tunai (Rp)
      23.0, // QRIS / Non-Tunai (Rp)
    ]);

    final saved = excel.save();
    if (saved == null) return null;
    return Uint8List.fromList(saved);
  }

  /// Export transaksi ke .xlsx lalu buka share sheet / save dialog.
  /// [rows] adalah hasil query [AppDatabase.salesForExport].
  Future<void> export({
    required BuildContext context,
    required List<Map<String, Object?>> rows,
    required DateTime from,
    required DateTime to,
    required String periodLabel,
  }) async {
    final bytes = buildWorkbookBytes(
      rows: rows,
      from: from,
      to: to,
      periodLabel: periodLabel,
    );
    if (bytes == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gagal membuat file Excel.')),
        );
      }
      return;
    }

    final safeName = periodLabel.replaceAll(' ', '_').replaceAll('/', '-');
    final fileName = 'karsa_co_$safeName.xlsx';

    try {
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        final location = await getSaveLocation(
          suggestedName: fileName,
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Excel', extensions: ['xlsx']),
          ],
        );
        if (location == null) return;
        await File(location.path).writeAsBytes(bytes);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('File tersimpan di ${location.path}')),
          );
        }
        return;
      }

      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes);

      await Share.shareXFiles([
        XFile(
          file.path,
          mimeType:
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        ),
      ], subject: 'Rekap $periodLabel — Kedai Kopi Karsa.co POS');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Gagal menyimpan file: $e')));
      }
    }
  }

  // ── Category Sheet Builder (Minuman / Makanan) ────────────────────────────

  void _buildCategorySheet(
    Excel excel, {
    required String sheetName,
    required String title,
    required String subtitle,
    required ExcelColor bannerColor,
    required ExcelColor headerBg,
    required ExcelColor highlightColor,
    required List<Map<String, Object?>> items,
    required int txCount,
    required int totalQty,
    required int totalRevenue,
    required int cashRevenue,
    required int nonCashRevenue,
    required String emptyMessage,
    required String totalLabel,
  }) {
    final sheet = excel[sheetName];
    _addTitleBanner(
      sheet,
      title: title,
      subtitle: subtitle,
      columnCount: 14,
      bannerColor: bannerColor,
    );

    // KPI Pembagian Khusus Kategori (baris 3..5)
    _writeKpiPair(
      sheet,
      rowIndex: 3,
      labelStartCol: 0,
      labelEndCol: 2,
      valueCol: 3,
      label: 'Total Omzet $sheetName (IDR)',
      value: totalRevenue,
      isCurrency: true,
      highlightColor: highlightColor,
    );
    _writeKpiPair(
      sheet,
      rowIndex: 4,
      labelStartCol: 0,
      labelEndCol: 2,
      valueCol: 3,
      label: 'Total Transaksi ($sheetName)',
      value: txCount,
      isCurrency: false,
    );
    _writeKpiPair(
      sheet,
      rowIndex: 5,
      labelStartCol: 0,
      labelEndCol: 2,
      valueCol: 3,
      label: 'Total Qty $sheetName Terjual',
      value: totalQty,
      isCurrency: false,
    );

    _writeKpiPair(
      sheet,
      rowIndex: 3,
      labelStartCol: 5,
      labelEndCol: 7,
      valueCol: 8,
      label: 'Tunai $sheetName (Rp)',
      value: cashRevenue,
      isCurrency: true,
    );
    _writeKpiPair(
      sheet,
      rowIndex: 4,
      labelStartCol: 5,
      labelEndCol: 7,
      valueCol: 8,
      label: 'QRIS / Non-Tunai $sheetName (Rp)',
      value: nonCashRevenue,
      isCurrency: true,
    );
    sheet.setRowHeight(6, 10);

    const headerRow = 7;
    _addTableHeaderRow(
      sheet,
      rowIndex: headerRow,
      headers: const [
        'No',
        'No. Transaksi',
        'Tanggal',
        'Jam',
        'Nama Pelanggan',
        'Metode Bayar',
        'Kategori',
        'Produk',
        'Kustomisasi',
        'Catatan',
        'Qty',
        'Harga Satuan (Rp)',
        'Tambahan (Rp)',
        'Subtotal (Rp)',
      ],
      headerBg: headerBg,
      rightAlignedCols: const {11, 12, 13},
      leftAlignedCols: const {1, 4, 7, 8, 9},
    );

    int rowIdx = headerRow + 1;
    if (items.isEmpty) {
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx),
        CellIndex.indexByColumnRow(columnIndex: 13, rowIndex: rowIdx),
      );
      final emptyStyle = CellStyle(
        italic: true,
        fontSize: 10,
        fontColorHex: _darkText,
        backgroundColorHex: _white,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        leftBorder: _thinBorder,
        rightBorder: _thinBorder,
        topBorder: _thinBorder,
        bottomBorder: _thinBorder,
      );
      for (int c = 0; c < 14; c++) {
        sheet
            .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: rowIdx))
            .cellStyle = emptyStyle;
      }
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
          .value = TextCellValue(emptyMessage);
      sheet.setRowHeight(rowIdx, 24);
      rowIdx++;
    } else {
      for (int i = 0; i < items.length; i++) {
        final row = items[i];
        final dt = DateTime.parse(row['created_at'] as String).toLocal();
        final category = (row['product_category'] as String?) ?? sheetName;
        final unitPrice = (row['unit_price'] as int?) ?? 0;
        final extra = (row['extra'] as int?) ?? 0;
        final qty = (row['quantity'] as int?) ?? 0;
        final subtotal = (unitPrice + extra) * qty;

        _writeDataRow(
          sheet,
          rowIndex: rowIdx,
          values: [
            i + 1,
            row['transaction_number'] as String,
            '${_pad(dt.day)}/${_pad(dt.month)}/${dt.year}',
            '${_pad(dt.hour)}:${_pad(dt.minute)}',
            row['customer_name'] as String,
            row['payment_method'] as String,
            category,
            row['product_name'] as String,
            (row['options'] as String?) ?? '',
            (row['note'] as String?) ?? '',
            qty,
            unitPrice,
            extra,
            subtotal,
          ],
          zebra: i.isOdd,
          currencyCols: const {11, 12, 13},
          centerCols: const {0, 2, 3, 5, 6, 10},
          intCountCols: const {0, 10},
        );
        rowIdx++;
      }
    }

    _writeTotalRow(
      sheet,
      rowIndex: rowIdx,
      values: [
        '',
        totalLabel,
        '',
        '',
        '',
        '',
        '',
        '${items.length} baris item',
        '',
        '',
        totalQty,
        '',
        '',
        totalRevenue,
      ],
      currencyCols: const {13},
      centerCols: const {10},
      intCountCols: const {10},
    );

    _setColumnWidths(sheet, const [
      6.0, // No
      22.0, // No. Transaksi
      14.0, // Tanggal
      10.0, // Jam
      20.0, // Nama Pelanggan
      16.0, // Metode Bayar
      13.0, // Kategori
      24.0, // Produk
      22.0, // Kustomisasi
      18.0, // Catatan
      8.0, // Qty
      19.0, // Harga Satuan (Rp)
      17.0, // Tambahan (Rp)
      20.0, // Subtotal (Rp)
    ]);
  }

  // ── Styling & Layout Helpers ──────────────────────────────────────────────

  void _addTitleBanner(
    Sheet sheet, {
    required String title,
    required String subtitle,
    required int columnCount,
    required ExcelColor bannerColor,
  }) {
    final lastCol = columnCount - 1;
    final titleStyle = CellStyle(
      bold: true,
      fontSize: 14,
      fontColorHex: _white,
      backgroundColorHex: bannerColor,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
    );
    final subtitleStyle = CellStyle(
      italic: true,
      fontSize: 10,
      fontColorHex: _brandBrown,
      backgroundColorHex: _subtitleBg,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      bottomBorder: _headerBorder,
    );

    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: lastCol, rowIndex: 0),
    );
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1),
      CellIndex.indexByColumnRow(columnIndex: lastCol, rowIndex: 1),
    );

    for (int c = 0; c <= lastCol; c++) {
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0))
          .cellStyle = titleStyle;
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 1))
          .cellStyle = subtitleStyle;
    }

    sheet
        .cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0))
        .value = TextCellValue(title);
    sheet
        .cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1))
        .value = TextCellValue(subtitle);

    sheet.setRowHeight(0, 30);
    sheet.setRowHeight(1, 22);
    sheet.setRowHeight(2, 10);
  }

  void _writeKpiPair(
    Sheet sheet, {
    required int rowIndex,
    required int labelStartCol,
    required int labelEndCol,
    required int valueCol,
    required String label,
    required int value,
    required bool isCurrency,
    ExcelColor? highlightColor,
  }) {
    final labelStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: _brandBrown,
      backgroundColorHex: _kpiLabelBg,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      leftBorder: _thinBorder,
      rightBorder: _thinBorder,
      topBorder: _thinBorder,
      bottomBorder: _thinBorder,
    );
    final valueStyle = CellStyle(
      bold: true,
      fontSize: highlightColor != null ? 11 : 10,
      fontColorHex: highlightColor ?? _darkText,
      backgroundColorHex: _kpiValueBg,
      horizontalAlign: HorizontalAlign.Right,
      verticalAlign: VerticalAlign.Center,
      leftBorder: _thinBorder,
      rightBorder: _thinBorder,
      topBorder: _thinBorder,
      bottomBorder: _thinBorder,
      numberFormat: isCurrency ? idrNumFormat : countNumFormat,
    );

    if (labelEndCol > labelStartCol) {
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: labelStartCol, rowIndex: rowIndex),
        CellIndex.indexByColumnRow(columnIndex: labelEndCol, rowIndex: rowIndex),
      );
    }
    for (int c = labelStartCol; c <= labelEndCol; c++) {
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: rowIndex))
          .cellStyle = labelStyle;
    }
    sheet
        .cell(
          CellIndex.indexByColumnRow(
            columnIndex: labelStartCol,
            rowIndex: rowIndex,
          ),
        )
        .value = TextCellValue(label);

    final valueCell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: valueCol, rowIndex: rowIndex),
    );
    valueCell.value = IntCellValue(value);
    valueCell.cellStyle = valueStyle;
    sheet.setRowHeight(rowIndex, 22);
  }

  void _addTableHeaderRow(
    Sheet sheet, {
    required int rowIndex,
    required List<String> headers,
    required ExcelColor headerBg,
    Set<int> rightAlignedCols = const {},
    Set<int> leftAlignedCols = const {},
  }) {
    for (int i = 0; i < headers.length; i++) {
      final align = rightAlignedCols.contains(i)
          ? HorizontalAlign.Right
          : leftAlignedCols.contains(i)
          ? HorizontalAlign.Left
          : HorizontalAlign.Center;
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: i, rowIndex: rowIndex),
      );
      cell.value = TextCellValue(headers[i]);
      cell.cellStyle = CellStyle(
        bold: true,
        fontSize: 10,
        backgroundColorHex: headerBg,
        fontColorHex: _white,
        horizontalAlign: align,
        verticalAlign: VerticalAlign.Center,
        leftBorder: _headerBorder,
        rightBorder: _headerBorder,
        topBorder: _headerBorder,
        bottomBorder: _headerBorder,
      );
    }
    sheet.setRowHeight(rowIndex, 26);
  }

  void _writeDataRow(
    Sheet sheet, {
    required int rowIndex,
    required List<Object?> values,
    required bool zebra,
    Set<int> currencyCols = const {},
    Set<int> centerCols = const {},
    Set<int> intCountCols = const {},
    int? statusCol,
    int? statusCode,
    int? groupCol,
    bool isFoodRow = false,
  }) {
    final bg = zebra ? _zebraBg : _white;
    for (int col = 0; col < values.length; col++) {
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIndex),
      );
      final v = values[col];
      final isCurrency = currencyCols.contains(col);
      final isCount = intCountCols.contains(col);

      if (v is int) {
        cell.value = IntCellValue(v);
      } else if (v is double) {
        cell.value = DoubleCellValue(v);
      } else {
        cell.value = TextCellValue(v?.toString() ?? '');
      }

      final align = isCurrency
          ? HorizontalAlign.Right
          : centerCols.contains(col)
          ? HorizontalAlign.Center
          : HorizontalAlign.Left;

      ExcelColor fontColor = _darkText;
      bool bold = false;
      if (statusCol == col && statusCode != null) {
        bold = true;
        fontColor = (statusCode == 2 || statusCode == 3)
            ? _greenText
            : _amberText;
      } else if (groupCol == col) {
        bold = true;
        fontColor = isFoodRow ? _foodAccentText : _drinkAccentText;
      }

      cell.cellStyle = CellStyle(
        bold: bold,
        fontSize: 10,
        fontColorHex: fontColor,
        backgroundColorHex: bg,
        horizontalAlign: align,
        verticalAlign: VerticalAlign.Center,
        leftBorder: _thinBorder,
        rightBorder: _thinBorder,
        topBorder: _thinBorder,
        bottomBorder: _thinBorder,
        numberFormat: isCurrency
            ? idrNumFormat
            : isCount
            ? countNumFormat
            : NumFormat.standard_0,
      );
    }
    sheet.setRowHeight(rowIndex, 21);
  }

  void _writeTotalRow(
    Sheet sheet, {
    required int rowIndex,
    required List<Object?> values,
    Set<int> currencyCols = const {},
    Set<int> centerCols = const {},
    Set<int> intCountCols = const {},
  }) {
    for (int col = 0; col < values.length; col++) {
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIndex),
      );
      final v = values[col];
      final isCurrency = currencyCols.contains(col);
      final isCount = intCountCols.contains(col);

      if (v is int) {
        cell.value = IntCellValue(v);
      } else if (v is double) {
        cell.value = DoubleCellValue(v);
      } else {
        cell.value = TextCellValue(v?.toString() ?? '');
      }

      final align = isCurrency
          ? HorizontalAlign.Right
          : centerCols.contains(col)
          ? HorizontalAlign.Center
          : HorizontalAlign.Left;

      cell.cellStyle = CellStyle(
        bold: true,
        fontSize: 11,
        fontColorHex: _brandBrown,
        backgroundColorHex: _totalBg,
        horizontalAlign: align,
        verticalAlign: VerticalAlign.Center,
        leftBorder: _thinBorder,
        rightBorder: _thinBorder,
        topBorder: _totalTopBorder,
        bottomBorder: _totalBottomBorder,
        numberFormat: isCurrency
            ? idrNumFormat
            : isCount
            ? countNumFormat
            : NumFormat.standard_0,
      );
    }
    sheet.setRowHeight(rowIndex, 26);
  }

  void _setColumnWidths(Sheet sheet, List<double> widths) {
    for (int i = 0; i < widths.length; i++) {
      sheet.setColumnWidth(i, widths[i]);
    }
  }

  bool _isCashMethod(String method) {
    final lower = method.toLowerCase();
    return lower.contains('tunai') || lower.contains('cash');
  }

  String _pad(int n) => n.toString().padLeft(2, '0');

  String _statusLabel(int status) => switch (status) {
    0 => 'Baru',
    1 => 'Dibuat',
    2 => 'Selesai',
    3 => 'Diambil',
    _ => 'Unknown',
  };
}

class _TxStat {
  _TxStat({
    required this.row,
    required this.dt,
    required this.isCash,
  });

  final Map<String, Object?> row;
  final DateTime dt;
  final bool isCash;
  int drinkTotal = 0;
  int foodTotal = 0;
}

class _DailyStat {
  final seenTxIds = <int>{};
  int txCount = 0;
  int drinkRevenue = 0;
  int foodRevenue = 0;
  int cashRevenue = 0;
  int nonCashRevenue = 0;
  int revenue = 0;
}
