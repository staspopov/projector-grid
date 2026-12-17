import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const productNotice =
    '''Projector Control is a modified version of Projector Grid.
Original software © 2025-2026 Aleksei Vlasov.
Modified on 2026-12-17 for independent installation, branding and profiles.
You may redistribute and modify this software under the GNU GPL v3.
It comes without warranty. See the license text below.''';

Stream<LicenseEntry> productLicenses() async* {
  final license = await rootBundle.loadString('LICENSE.md');
  yield LicenseEntryWithLineBreaks(const [
    'Projector Control',
  ], '$productNotice\n\n$license');
}
