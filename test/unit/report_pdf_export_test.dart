import 'package:flutter_test/flutter_test.dart';
import 'package:school_admin/utils/report_pdf_export.dart';

/// A whole-school report runs past the pdf package's default 20 pages. The
/// Consolidated Summary for 1150 students (2026-12-08) failed with "Could not
/// build the PDF" until the report MultiPage was given a higher page limit.
void main() {
  test('a whole-school Consolidated Summary (1150 students, 20 columns) builds', () async {
    final headers = ['S. NO.', 'ADM NO', 'NAME', 'STANDARD', 'SECTION', for (var i = 0; i < 15; i++) 'AMOUNT $i'];
    final rows = [
      for (var r = 0; r < 1150; r++)
        ['${r + 1}', 'ADM${r.toString().padLeft(5, '0')}', 'STUDENT NAME $r', 'UKG', 'UKG A', for (var i = 0; i < 15; i++) '25,000'],
    ];
    final bytes = await buildReportPdf(
      insName: 'DEMO SCHOOL',
      insAddress: 'ADDRESS',
      insCity: 'CITY',
      title: 'CONSOLIDATED SUMMARY',
      subtitle: 'Scope : All',
      headers: headers,
      rows: rows,
      rightAlign: {for (var i = 5; i < 20; i++) i},
      landscape: true,
      footNote: 'Students : 1150',
    );
    expect(bytes.length, greaterThan(10000));
  });
}
