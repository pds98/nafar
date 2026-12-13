/// Countries offered in the phone sign-in picker.
///
/// Senegal first, then the diaspora and the region. Names are endonyms (the
/// country's own name), so the list reads the same whatever the UI language.
/// Any other calling code can still be typed by hand in the field.
library;

class Country {
  const Country(this.iso, this.dialCode, this.name);

  /// ISO 3166-1 alpha-2 code, used for the flag.
  final String iso;

  /// Calling code with its `+`, e.g. `+221`.
  final String dialCode;
  final String name;

  /// Flag emoji built from the ISO code's regional indicator symbols.
  String get flag => String.fromCharCodes(
        iso.toUpperCase().codeUnits.map((c) => 0x1F1E6 + c - 0x41),
      );
}

const List<Country> phoneCountries = <Country>[
  Country('SN', '+221', 'Sénégal'),
  Country('CA', '+1', 'Canada'),
  Country('US', '+1', 'United States'),
  Country('FR', '+33', 'France'),
  Country('IT', '+39', 'Italia'),
  Country('ES', '+34', 'España'),
  Country('BE', '+32', 'Belgique'),
  Country('CH', '+41', 'Suisse'),
  Country('DE', '+49', 'Deutschland'),
  Country('GB', '+44', 'United Kingdom'),
  Country('PT', '+351', 'Portugal'),
  Country('GM', '+220', 'The Gambia'),
  Country('MR', '+222', 'موريتانيا Mauritanie'),
  Country('ML', '+223', 'Mali'),
  Country('GN', '+224', 'Guinée'),
  Country('GW', '+245', 'Guiné-Bissau'),
  Country('CI', '+225', "Côte d'Ivoire"),
  Country('BF', '+226', 'Burkina Faso'),
  Country('NE', '+227', 'Niger'),
  Country('CV', '+238', 'Cabo Verde'),
  Country('NG', '+234', 'Nigeria'),
  Country('GH', '+233', 'Ghana'),
  Country('CM', '+237', 'Cameroun'),
  Country('GA', '+241', 'Gabon'),
  Country('CG', '+242', 'Congo'),
  Country('CD', '+243', 'RD Congo'),
  Country('MA', '+212', 'المغرب Maroc'),
  Country('DZ', '+213', 'الجزائر Algérie'),
  Country('TN', '+216', 'تونس Tunisie'),
  Country('EG', '+20', 'مصر Egypt'),
  Country('SA', '+966', 'السعودية Saudi Arabia'),
  Country('AE', '+971', 'الإمارات UAE'),
  Country('QA', '+974', 'قطر Qatar'),
  Country('TR', '+90', 'Türkiye'),
  Country('CN', '+86', '中国 China'),
];

/// First listed country using [dialCode] (`+1` → Canada), or `null`.
Country? countryForDialCode(String dialCode) {
  for (final c in phoneCountries) {
    if (c.dialCode == dialCode) return c;
  }
  return null;
}
