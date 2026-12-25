# ip, iw, iptables and tc live in sbin
case ":$PATH:" in *:/usr/sbin:*) ;; *) PATH="$PATH:/usr/local/sbin:/usr/sbin:/sbin" ;; esac
case " $(id -Gn) " in *" netdev "*) export NMAP_PRIVILEGED=1 ;; esac
