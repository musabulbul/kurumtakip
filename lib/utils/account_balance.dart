class AccountBalance {
  const AccountBalance(this.net);
  final double net;
  double get debt => net > 0 ? net : 0;
  double get credit => net < 0 ? -net : 0;
  String get label => net > 0
      ? 'borç'
      : net < 0
      ? 'alacak'
      : 'bakiye';
}
