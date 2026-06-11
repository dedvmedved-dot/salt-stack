iptables-persistent:
  pkg.installed

allow_http:
  iptables.append:
    - table: filter
    - chain: INPUT
    - protocol: tcp
    - dport: 80
    - jump: ACCEPT
    - require:
      - pkg: iptables-persistent

allow_ssh:
  iptables.append:
    - table: filter
    - chain: INPUT
    - protocol: tcp
    - dport: 22
    - jump: ACCEPT
    - require:
      - pkg: iptables-persistent
