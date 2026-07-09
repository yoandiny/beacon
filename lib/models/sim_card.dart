class SimCard {
  const SimCard({
    required this.id,
    required this.label,
    required this.operatorName,
    required this.number,
    this.detected = false,
    this.subscriptionId,
  });

  final String id;
  final String label;
  final String operatorName;
  final String number;
  final bool detected;

  /// Android subscription ID used to target a specific SIM slot when sending
  /// SMS via [another_telephony]. Populated only for auto-detected SIM cards.
  final int? subscriptionId;

  String get title => label.isNotEmpty ? label : operatorName;

  String get subtitle {
    final parts = <String>[];
    if (operatorName.isNotEmpty) {
      parts.add(operatorName);
    }
    if (number.isNotEmpty) {
      parts.add(number);
    }
    return parts.isEmpty ? 'Informations non renseignees' : parts.join(' • ');
  }

  String get displayName {
    final parts = <String>[];
    if (operatorName.isNotEmpty) {
      parts.add(operatorName);
    }
    if (number.isNotEmpty) {
      parts.add(number);
    }
    if (parts.isEmpty && label.isNotEmpty) {
      parts.add(label);
    }
    return parts.isEmpty ? 'Puce sans nom' : parts.join(' • ');
  }

  SimCard copyWith({
    String? label,
    String? operatorName,
    String? number,
    bool? detected,
    int? subscriptionId,
  }) {
    return SimCard(
      id: id,
      label: label ?? this.label,
      operatorName: operatorName ?? this.operatorName,
      number: number ?? this.number,
      detected: detected ?? this.detected,
      subscriptionId: subscriptionId ?? this.subscriptionId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'operatorName': operatorName,
        'number': number,
        'detected': detected,
        'subscriptionId': subscriptionId,
      };

  factory SimCard.fromJson(Map<String, dynamic> json) {
    return SimCard(
      id: json['id'] as String? ?? '',
      label: json['label'] as String? ?? '',
      operatorName: json['operatorName'] as String? ?? '',
      number: json['number'] as String? ?? '',
      detected: json['detected'] as bool? ?? false,
      subscriptionId: json['subscriptionId'] as int?,
    );
  }
}
