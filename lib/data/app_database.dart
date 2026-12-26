import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/cart_item.dart';
import '../models/accounting.dart';
import '../models/product.dart';

class AppDatabase {
  late Database db;
  late DatabaseFactory _factory;
  String dbPath = '';
  bool _inMemory = false;

  Future<void> initialize({bool inMemory = false}) async {
    _inMemory = inMemory;
    final desktop =
        inMemory ||
        (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.windows ||
                defaultTargetPlatform == TargetPlatform.linux));
    if (desktop) sqfliteFfiInit();
    _factory = inMemory
        ? databaseFactoryFfiNoIsolate
        : desktop
        ? databaseFactoryFfi
        : sqflite.databaseFactory;

    String dbDirectory = '';
    if (!inMemory) {
      if (desktop) {
        try {
          final supportDir = await getApplicationSupportDirectory();
          dbDirectory = supportDir.path;
          await Directory(dbDirectory).create(recursive: true);
          final oldPath = p.join(
            await _factory.getDatabasesPath(),
            'kopi_kita.db',
          );
          final newPath = p.join(dbDirectory, 'kopi_kita.db');
          if (File(oldPath).existsSync() && !File(newPath).existsSync()) {
            await File(oldPath).copy(newPath);
          }
        } catch (_) {
          dbDirectory = await _factory.getDatabasesPath();
        }
      } else {
        dbDirectory = await _factory.getDatabasesPath();
      }
    }

    dbPath = inMemory
        ? inMemoryDatabasePath
        : p.join(dbDirectory, 'kopi_kita.db');
    await _open();
  }

  Future<void> _open() async {
    db = await _factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 12,
        onCreate: _create,
        onUpgrade: _upgrade,
      ),
    );
  }

  Future<void> _upgrade(
    Database database,
    int oldVersion,
    int newVersion,
  ) async {
    // Versi 2-7: migrasi lama dipertahankan agar data existing tidak rusak
    if (oldVersion < 2) {
      await database.execute(
        'ALTER TABLE products ADD COLUMN cost INTEGER NOT NULL DEFAULT 0',
      );
      await database.execute(
        'ALTER TABLE sale_items ADD COLUMN unit_cost INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 3) {
      await database.update('sale_items', {'product_id': null});
      await database.delete('products');
    }
    if (oldVersion < 4) {
      await database.execute(
        "ALTER TABLE products ADD COLUMN addon_name TEXT NOT NULL DEFAULT ''",
      );
      await database.execute(
        'ALTER TABLE products ADD COLUMN addon_price INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 5) {
      await database.execute(
        "ALTER TABLE products ADD COLUMN ice_option TEXT NOT NULL DEFAULT 'Normal Ice'",
      );
      await database.execute(
        "ALTER TABLE products ADD COLUMN sugar_option TEXT NOT NULL DEFAULT 'Normal Sugar'",
      );
      await database.execute('ALTER TABLE products ADD COLUMN image BLOB');
      await database.execute(
        "ALTER TABLE products ADD COLUMN addons_json TEXT NOT NULL DEFAULT '[]'",
      );
      for (final row in await database.query('products')) {
        final name = row['addon_name'] as String;
        if (name.isNotEmpty) {
          await database.update(
            'products',
            {
              'addons_json': jsonEncode([
                {'name': name, 'price': row['addon_price']},
              ]),
            },
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        }
      }
    }
    if (oldVersion < 6) {
      // Buat tabel akuntansi lama jika belum ada (agar tidak error saat drop)
      await database.execute(
        'ALTER TABLE inventory ADD COLUMN purchase_price INTEGER NOT NULL DEFAULT 0',
      ).catchError((_) async => 0);
      await database.execute(
        'ALTER TABLE inventory ADD COLUMN package_quantity REAL NOT NULL DEFAULT 1',
      ).catchError((_) async => 0);
    }
    if (oldVersion < 7) {
      // Migrasi unit lama kg→gram, L→ml
    }
    // v8: hapus tabel yang tidak diperlukan lagi
    if (oldVersion < 8) {
      await database
          .execute('DROP TABLE IF EXISTS inventory')
          .catchError((_) async => 0);
      await database
          .execute('DROP TABLE IF EXISTS recipes')
          .catchError((_) async => 0);
      await database
          .execute('DROP TABLE IF EXISTS expenses')
          .catchError((_) async => 0);
      await database
          .execute('DROP TABLE IF EXISTS stock_movements')
          .catchError((_) async => 0);
    }
    // v9: tambah kolom syrups_json ke products
    if (oldVersion < 9) {
      await database.execute(
        "ALTER TABLE products ADD COLUMN syrups_json TEXT NOT NULL DEFAULT '[]'",
      ).catchError((_) async => 0);
    }
    // v10: tambah kolom daily_number ke sales
    if (oldVersion < 10) {
      await database.execute(
        'ALTER TABLE sales ADD COLUMN daily_number INTEGER NOT NULL DEFAULT 0',
      ).catchError((_) async => 0);
    }
    // v11: tambah kolom order_type ke sales
    if (oldVersion < 11) {
      await database.execute(
        "ALTER TABLE sales ADD COLUMN order_type TEXT NOT NULL DEFAULT 'Dine In'",
      ).catchError((_) async => 0);
    }
    // v12: tambah kolom product_category ke sale_items dan backfill dari products
    if (oldVersion < 12) {
      await database.execute(
        "ALTER TABLE sale_items ADD COLUMN product_category TEXT NOT NULL DEFAULT ''",
      ).catchError((_) async => 0);
      await database.execute('''
        UPDATE sale_items
        SET product_category = COALESCE(
          (SELECT p.category FROM products p WHERE p.id = sale_items.product_id LIMIT 1),
          (SELECT p.category FROM products p WHERE LOWER(p.name) = LOWER(sale_items.product_name) LIMIT 1),
          ''
        )
        WHERE product_category = ''
      ''').catchError((_) async => 0);
    }
  }

  Future<void> close() => db.close();

  Future<void> _create(Database database, int version) async {
    await database.execute('''CREATE TABLE products(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      price INTEGER NOT NULL CHECK(price >= 0),
      category TEXT NOT NULL,
      available INTEGER NOT NULL DEFAULT 1,
      addon_name TEXT NOT NULL DEFAULT '',
      addon_price INTEGER NOT NULL DEFAULT 0 CHECK(addon_price >= 0),
      ice_option TEXT NOT NULL DEFAULT 'Normal Ice',
      sugar_option TEXT NOT NULL DEFAULT 'Normal Sugar',
      image BLOB,
      addons_json TEXT NOT NULL DEFAULT '[]',
      syrups_json TEXT NOT NULL DEFAULT '[]'
    )''');
    await database.execute('''CREATE TABLE sales(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      transaction_number TEXT NOT NULL UNIQUE,
      customer_name TEXT NOT NULL,
      payment_method TEXT NOT NULL,
      order_type TEXT NOT NULL DEFAULT 'Dine In',
      total INTEGER NOT NULL,
      status INTEGER NOT NULL DEFAULT 0,
      daily_number INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL
    )''');
    await database.execute('''CREATE TABLE sale_items(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      sale_id INTEGER NOT NULL REFERENCES sales(id) ON DELETE CASCADE,
      product_id INTEGER,
      product_name TEXT NOT NULL,
      product_category TEXT NOT NULL DEFAULT '',
      quantity INTEGER NOT NULL,
      unit_price INTEGER NOT NULL,
      extra INTEGER NOT NULL DEFAULT 0,
      options TEXT NOT NULL DEFAULT '',
      note TEXT NOT NULL DEFAULT ''
    )''');
    await database.execute('''CREATE TABLE settings(
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    )''');
  }

  // ── Products ──────────────────────────────────────────────────────────────

  Future<List<Product>> products() async => (await db.query(
    'products',
    orderBy: 'name',
  )).map(Product.fromMap).toList();

  Future<int> addProduct(Product product) => db.insert('products', {
    'name': product.name,
    'price': product.price,
    'category': product.category,
    'available': product.available ? 1 : 0,
    'ice_option': product.iceOption,
    'sugar_option': product.sugarOption,
    'image': product.image,
    'addons_json': product.addonsJson,
    'syrups_json': product.syrupsJson,
  });

  Future<void> updateProduct(Product product) => db.update(
    'products',
    {
      'name': product.name,
      'price': product.price,
      'category': product.category,
      'available': product.available ? 1 : 0,
      'ice_option': product.iceOption,
      'sugar_option': product.sugarOption,
      'image': product.image,
      'addons_json': product.addonsJson,
      'syrups_json': product.syrupsJson,
    },
    where: 'id = ?',
    whereArgs: [product.id],
  );

  Future<void> deleteProduct(int id) async {
    await db.update(
      'sale_items',
      {'product_id': null},
      where: 'product_id = ?',
      whereArgs: [id],
    );
    await db.delete('products', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> setProductAvailability(int id, bool available) => db.update(
    'products',
    {'available': available ? 1 : 0},
    where: 'id = ?',
    whereArgs: [id],
  );

  // ── Sales ─────────────────────────────────────────────────────────────────

  /// Awal hari operasional aktif dalam waktu WITA (UTC+8), direpresentasikan
  /// sebagai nilai kalender (wall-clock) WITA pada objek DateTime UTC.
  /// - Senin–Jumat: reset pukul 00:00 WITA
  /// - Sabtu–Minggu: reset pukul 01:00 WITA
  static DateTime businessDayStartWita([DateTime? now]) {
    final nowUtc = (now ?? DateTime.now()).toUtc();
    final nowWita = nowUtc.add(const Duration(hours: 8));
    final isWeekend =
        nowWita.weekday == DateTime.saturday ||
        nowWita.weekday == DateTime.sunday;
    final resetHour = isWeekend ? 1 : 0;

    if (nowWita.hour < resetHour) {
      final prevDay = DateTime.utc(nowWita.year, nowWita.month, nowWita.day - 1);
      final prevIsWeekend =
          prevDay.weekday == DateTime.saturday ||
          prevDay.weekday == DateTime.sunday;
      final prevResetHour = prevIsWeekend ? 1 : 0;
      return DateTime.utc(
        prevDay.year,
        prevDay.month,
        prevDay.day,
        prevResetHour,
      );
    }

    return DateTime.utc(nowWita.year, nowWita.month, nowWita.day, resetHour);
  }

  /// Awal hari operasional aktif dalam instant UTC sesungguhnya.
  static DateTime businessDayStartUtc([DateTime? now]) =>
      businessDayStartWita(now).subtract(const Duration(hours: 8));

  /// Hitung nomor urut order untuk hari operasional ini berdasarkan waktu WITA (UTC+8).
  /// - Senin–Jumat: reset pukul 00:00 WITA
  /// - Sabtu–Minggu: reset pukul 01:00 WITA
  Future<int> nextDailyNumber({DateTime? now}) async {
    final rows = await recentSales(now: now);
    if (rows.isEmpty) return 1;
    var maxNum = 0;
    for (final row in rows) {
      final numVal = (row['daily_number'] as int?) ?? 0;
      if (numVal > maxNum) maxNum = numVal;
    }
    return (maxNum > rows.length ? maxNum : rows.length) + 1;
  }

  Future<int> saveSale({
    required String transactionNumber,
    required String customerName,
    required String paymentMethod,
    required DateTime createdAt,
    required List<CartItem> items,
    required int dailyNumber,
    String orderType = 'Dine In',
  }) async {
    return db.transaction((txn) async {
      final total = items.fold<int>(0, (sum, item) => sum + item.total);
      final saleId = await txn.insert('sales', {
        'transaction_number': transactionNumber,
        'customer_name': customerName,
        'payment_method': paymentMethod,
        'order_type': orderType,
        'total': total,
        'daily_number': dailyNumber,
        'created_at': createdAt.toIso8601String(),
      });
      for (final item in items) {
        await txn.insert('sale_items', {
          'sale_id': saleId,
          'product_id': item.product.id,
          'product_name': item.product.name,
          'product_category': item.product.category,
          'quantity': item.qty,
          'unit_price': item.product.price,
          'extra': item.extra,
          'options': item.options,
          'note': item.note,
        });
      }
      return dailyNumber;
    });
  }

  /// Ambil transaksi untuk hari operasional saat ini (WITA).
  /// Reset otomatis pukul 00:00 WITA (Sen–Jum) dan 01:00 WITA (Sab–Min).
  Future<List<Map<String, Object?>>> recentSales({DateTime? now}) async {
    final startUtc = businessDayStartUtc(now);
    // Ambil kandidat 1 hari lebih awal agar aman dari perbedaan zona waktu string ISO SQLite
    final candidateLocal = startUtc
        .toLocal()
        .subtract(const Duration(days: 1))
        .toIso8601String();
    final candidateUtc = startUtc
        .subtract(const Duration(days: 1))
        .toIso8601String();
    final minStr = candidateLocal.compareTo(candidateUtc) < 0
        ? candidateLocal
        : candidateUtc;
    final rows = await db.query(
      'sales',
      where: 'created_at >= ?',
      whereArgs: [minStr],
      orderBy: 'created_at DESC',
      limit: 500,
    );
    final filtered = rows.where((row) {
      final createdAt = DateTime.parse(row['created_at'] as String).toUtc();
      return !createdAt.isBefore(startUtc);
    }).toList();
    filtered.sort((a, b) {
      final dtA = DateTime.parse(a['created_at'] as String).toUtc();
      final dtB = DateTime.parse(b['created_at'] as String).toUtc();
      return dtB.compareTo(dtA);
    });
    return filtered;
  }

  Future<void> updateSaleStatus(int id, int status) =>
      db.update('sales', {'status': status}, where: 'id = ?', whereArgs: [id]);

  Future<List<SaleLine>> saleItems(int saleId) async => (await db.query(
    'sale_items',
    where: 'sale_id = ?',
    whereArgs: [saleId],
    orderBy: 'id',
  )).map(SaleLine.fromMap).toList();

  // ── Dashboard summary ─────────────────────────────────────────────────────

  Future<Map<String, Object?>> todaySummary({DateTime? now}) async {
    final rows = await recentSales(now: now);
    var revenue = 0;
    for (final row in rows) {
      revenue += (row['total'] as num?)?.round() ?? 0;
    }
    return {'revenue': revenue, 'transactions': rows.length};
  }

  Future<Map<String, Object?>> summaryForRange(
    DateTime from,
    DateTime to,
  ) async {
    final start = DateTime(from.year, from.month, from.day).toIso8601String();
    final end = DateTime(
      to.year,
      to.month,
      to.day,
      23,
      59,
      59,
      999,
      999,
    ).toIso8601String();
    final rows = await db.rawQuery(
      'SELECT COALESCE(SUM(total), 0) revenue, COUNT(*) transactions FROM sales WHERE created_at >= ? AND created_at <= ?',
      [start, end],
    );
    return rows.first;
  }

  Future<List<double>> revenueForDays(DateTime startDay, int count) async {
    final rows = await db.rawQuery(
      '''
      SELECT SUBSTR(created_at, 1, 10) day, SUM(total) total
      FROM sales WHERE created_at >= ? GROUP BY day
      ''',
      [DateTime(startDay.year, startDay.month, startDay.day).toIso8601String()],
    );
    final values = {
      for (final row in rows)
        row['day'] as String: (row['total'] as num).toDouble(),
    };
    return List.generate(count, (i) {
      final day = startDay
          .add(Duration(days: i))
          .toIso8601String()
          .substring(0, 10);
      return values[day] ?? 0;
    });
  }

  Future<Map<String, int>> topProducts() async => {
    for (final row in await db.rawQuery('''
      SELECT product_name, SUM(quantity) quantity
      FROM sale_items GROUP BY product_name
      ORDER BY quantity DESC LIMIT 5
    '''))
      row['product_name'] as String: (row['quantity'] as num).round(),
  };

  Future<List<double>> weeklyRevenue() async {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: 6));
    final rows = await db.rawQuery(
      '''
      SELECT SUBSTR(created_at, 1, 10) day, SUM(total) total
      FROM sales WHERE created_at >= ? GROUP BY day
      ''',
      [start.toIso8601String()],
    );
    final values = {
      for (final row in rows)
        row['day'] as String: (row['total'] as num).toDouble(),
    };
    return List.generate(7, (index) {
      final day = start
          .add(Duration(days: index))
          .toIso8601String()
          .substring(0, 10);
      return values[day] ?? 0;
    });
  }

  // ── Export ────────────────────────────────────────────────────────────────

  /// Ambil semua transaksi + item dalam rentang tanggal [from, to].
  Future<List<Map<String, Object?>>> salesForExport({
    required DateTime from,
    required DateTime to,
  }) async {
    final start = DateTime(from.year, from.month, from.day).toIso8601String();
    final end = DateTime(
      to.year,
      to.month,
      to.day,
      23,
      59,
      59,
      999,
      999,
    ).toIso8601String();
    return db.rawQuery(
      '''
      SELECT
        s.id,
        s.transaction_number,
        s.daily_number,
        s.customer_name,
        s.payment_method,
        s.total,
        s.status,
        s.created_at,
        si.product_name,
        COALESCE(
          NULLIF(si.product_category, ''),
          (SELECT p.category FROM products p WHERE p.id = si.product_id LIMIT 1),
          (SELECT p.category FROM products p WHERE LOWER(p.name) = LOWER(si.product_name) LIMIT 1),
          'Kopi'
        ) AS product_category,
        si.quantity,
        si.unit_price,
        si.extra,
        si.options,
        si.note
      FROM sales s
      JOIN sale_items si ON si.sale_id = s.id
      WHERE s.created_at >= ? AND s.created_at <= ?
      ORDER BY s.created_at ASC, s.id, si.id
      ''',
      [start, end],
    );
  }

  // ── Settings ──────────────────────────────────────────────────────────────

  Future<String?> getSetting(String key) async {
    final rows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String value) => db.insert(
    'settings',
    {'key': key, 'value': value},
    conflictAlgorithm: sqflite.ConflictAlgorithm.replace,
  );

  // ── Backup & Restore ──────────────────────────────────────────────────────

  /// Membuat snapshot file SQLite yang konsisten untuk di-backup.
  Future<Uint8List> exportDatabaseBytes() async {
    if (_inMemory) {
      throw StateError('Backup tidak tersedia untuk database sementara.');
    }
    try {
      await db.execute('PRAGMA wal_checkpoint(FULL)');
    } catch (_) {}

    final tempDir = await getTemporaryDirectory();
    final snapshotPath = p.join(
      tempDir.path,
      'kopi_kita_snapshot_${DateTime.now().microsecondsSinceEpoch}.db',
    );
    try {
      final escaped = snapshotPath.replaceAll("'", "''");
      await db.execute("VACUUM INTO '$escaped'");
      final bytes = await File(snapshotPath).readAsBytes();
      if (bytes.isNotEmpty) return bytes;
    } catch (_) {
      // Fallback: salin langsung dari file utama jika VACUUM INTO tidak didukung
    } finally {
      final f = File(snapshotPath);
      if (f.existsSync()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
    return File(dbPath).readAsBytes();
  }

  /// Memvalidasi apakah [sourcePath] adalah file backup SQLite Kopi Kita yang valid.
  Future<void> validateBackupFile(String sourcePath) async {
    final file = File(sourcePath);
    if (!await file.exists()) {
      throw const FileSystemException('File backup tidak ditemukan.');
    }
    final length = await file.length();
    if (length < 16) {
      throw const FormatException('File backup kosong atau rusak.');
    }
    final raf = await file.open();
    final header = await raf.read(16);
    await raf.close();
    final headerStr = String.fromCharCodes(header);
    if (headerStr != 'SQLite format 3\u0000') {
      throw const FormatException(
        'File yang dipilih bukan file database SQLite (.db) yang valid.',
      );
    }

    final testDb = await _factory.openDatabase(
      sourcePath,
      options: OpenDatabaseOptions(readOnly: true),
    );
    try {
      final tables = await testDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      final names = tables.map((r) => r['name'] as String).toSet();
      const requiredTables = {'products', 'sales', 'sale_items', 'settings'};
      final missing = requiredTables.difference(names);
      if (missing.isNotEmpty) {
        throw FormatException(
          'File backup tidak sesuai format aplikasi (tabel hilang: ${missing.join(', ')}).',
        );
      }
    } finally {
      await testDb.close();
    }
  }

  /// Memulihkan database dari file backup [sourcePath].
  Future<void> restoreDatabaseFromFile(String sourcePath) async {
    if (_inMemory) {
      throw StateError('Restore tidak tersedia untuk database sementara.');
    }
    await validateBackupFile(sourcePath);

    final backupFile = File('$dbPath.bak');
    final mainFile = File(dbPath);
    final hasOld = await mainFile.exists();
    if (hasOld) {
      await mainFile.copy(backupFile.path);
    }

    await db.close();
    try {
      for (final suffix in ['-wal', '-shm']) {
        final sideFile = File('$dbPath$suffix');
        if (await sideFile.exists()) {
          await sideFile.delete();
        }
      }
      await File(sourcePath).copy(dbPath);
      await _open();
    } catch (e) {
      if (hasOld && await backupFile.exists()) {
        await backupFile.copy(dbPath);
      }
      await _open();
      rethrow;
    } finally {
      if (await backupFile.exists()) {
        try {
          await backupFile.delete();
        } catch (_) {}
      }
    }
  }

  // ── Reset ─────────────────────────────────────────────────────────────────

  Future<void> reset() => db.transaction((txn) async {
    await txn.delete('sale_items');
    await txn.delete('sales');
    await txn.delete('products');
    await txn.delete('settings');
    await txn.execute("DELETE FROM sqlite_sequence WHERE name != 'settings'");
  });
}
