#!/bin/sh
#
# diagnostico-acl.sh - confere a infraestrutura de "gestao de usuarios com ACL"
# do LPAR2RRD (https://lpar2rrd.com/apache_auth.php) numa instalacao fora da
# Virtual Appliance.
#
# O procedimento do manual para esse caso tem quatro pontos, e e isto que se confere:
#   1. Apache: "AllowOverride AuthConfig FileInfo" nos <Directory> de www/ e do cgi
#   2. Apache reiniciado depois disso
#   3. html/.htaccess copiado para www/ e para o diretorio cgi, com o caminho
#      certo de etc/web_config/htusers.cfg
#   4. gestao de usuarios disponivel no produto (menu -> User management)
# O bin/acl_enable.sh e do procedimento da Virtual Appliance e NAO e esperado aqui.
#
# SOMENTE LEITURA. Nao imprime o conteudo de htusers.cfg nem de outro arquivo de
# senhas: so existencia, dono, modo, tamanho e quantidade de linhas.
#
# Uso, como root:
#   sh diagnostico-acl.sh 2>&1 | tee /root/acl-diag.txt
#   INPUTDIR=/home/lpar2rrd/lpar2rrd sh diagnostico-acl.sh
#   APACHE_CONF="/etc/httpd/conf.d /etc/httpd/conf" sh diagnostico-acl.sh

set -u
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${PATH:-}"

OK=0; FALTA=0; AVISO=0
ok()    { printf '  [ ok ]  %s\n' "$1"; OK=$((OK + 1)); }
falta() { printf '  [FALTA] %s\n' "$1"; FALTA=$((FALTA + 1)); }
aviso() { printf '  [ !! ]  %s\n' "$1"; AVISO=$((AVISO + 1)); }
tit()   { printf '\n== %s ==\n' "$1"; }
meta()  { ls -ldZ "$1" 2>/dev/null | awk '{printf "%s %s:%s", $1, $3, $4; if ($5 ~ /:/) printf " %s", $5}' ; }

INPUTDIR="${INPUTDIR:-}"
if [ -z "$INPUTDIR" ]; then
  for d in /home/lpar2rrd/lpar2rrd /home/stor2rrd/stor2rrd /opt/lpar2rrd /opt/stor2rrd; do
    [ -d "$d/bin" ] && INPUTDIR=$d && break
  done
fi
[ -n "$INPUTDIR" ] && [ -d "$INPUTDIR/bin" ] || { echo "nao achei a instalacao. Use: INPUTDIR=/caminho sh $0"; exit 1; }
CGIDIR=""; for d in "$INPUTDIR"/lpar2rrd-cgi "$INPUTDIR"/stor2rrd-cgi; do [ -d "$d" ] && CGIDIR=$d && break; done
WEBU=$(ps -eo user,comm 2>/dev/null | awk '$2 ~ /^(httpd|apache2)$/ && $1!="root" {print $1; exit}')

# o usuario do Apache le este arquivo? So da para testar como root.
web_le() {
  [ -n "$WEBU" ] && [ "$(id -u)" = 0 ] || return 2
  su -s /bin/sh "$WEBU" -c "test -r '$1'" 2>/dev/null
}

echo "diagnostico-acl: $(date '+%Y-%m-%d %H:%M:%S') em $(hostname) como $(id -un)"
echo "produto: $INPUTDIR   cgi: ${CGIDIR:-<nao encontrado>}   apache roda como: ${WEBU:-<nao esta rodando>}"

# ---------------------------------------------------------------- produto
tit "produto e edicao"
if [ -f "$INPUTDIR/bin/HostCfg.pm" ]; then echo "  produto: LPAR2RRD"; else echo "  produto: STOR2RRD (o manual consultado e do LPAR2RRD)"; fi
ed=$(perl -I"$INPUTDIR/bin" -MXoruxEdition -e 'print premium()' 2>/dev/null)
[ -z "$ed" ] && ed=$(cd "$INPUTDIR/bin" 2>/dev/null && perl -e 'for my $f ("./premium.pl","./standard.pl") { if (-f $f) { require $f; last } } print premium()' 2>/dev/null)
echo "  premium(): \"${ed:-?}\" (${#ed} caracteres; 6 = sem limites, 4 = gratuita)"

# --------------------------------------------------- acl_enable.sh (appliance)
tit "acl_enable.sh"
if [ -e "$INPUTDIR/bin/acl_enable.sh" ]; then
  ok "bin/acl_enable.sh existe ($(meta "$INPUTDIR/bin/acl_enable.sh"))"
else
  aviso "bin/acl_enable.sh nao existe. E ESPERADO: o manual o reserva a Virtual Appliance; fora dela vale o procedimento manual abaixo"
fi

# ------------------------------------------------- 3. .htaccess e htusers.cfg
tit ".htaccess e arquivo de usuarios"
HT="$INPUTDIR/html/.htaccess"
if [ -f "$HT" ]; then ok "modelo html/.htaccess existe ($(meta "$HT"))"
else falta "html/.htaccess nao existe: e dele que se copia para www/ e para o cgi"; fi

for d in "$INPUTDIR/www" ${CGIDIR:+"$CGIDIR"}; do
  rot="${d#$INPUTDIR/}"
  if [ ! -d "$d" ]; then falta "diretorio $rot nao existe"; continue; fi
  if [ -f "$d/.htaccess" ]; then
    if [ -f "$HT" ] && cmp -s "$HT" "$d/.htaccess"; then ok "$rot/.htaccess existe e e igual ao modelo ($(meta "$d/.htaccess"))"
    else aviso "$rot/.htaccess existe mas DIFERE do modelo html/.htaccess ($(meta "$d/.htaccess"))"; fi
    web_le "$d/.htaccess"; r=$?
    [ "$r" = 1 ] && falta "'$WEBU' nao le $rot/.htaccess (o manual manda copiar com umask 022)"
  else
    falta "$rot/.htaccess nao existe (passo 3 do manual: cp -p html/.htaccess $rot)"
  fi
done

echo "  -- diretivas de autenticacao de html/.htaccess (so as diretivas):"
if [ -f "$HT" ]; then
  grep -nE '^[[:space:]]*(Auth|Require|Satisfy|Order|Allow|Deny|ErrorDocument|SetEnv|RewriteEngine|RewriteRule|Header)' "$HT" | sed 's/^/     /'
  UF=$(grep -hE '^[[:space:]]*AuthUserFile' "$HT" | awk '{print $2}' | tr -d '"' | head -1)
  esperado="$INPUTDIR/etc/web_config/htusers.cfg"
  if [ -z "$UF" ]; then
    falta "html/.htaccess nao tem AuthUserFile"
  elif [ "$UF" != "$esperado" ]; then
    falta "AuthUserFile aponta para $UF, mas o arquivo de usuarios do produto fica em $esperado (o manual: 'make sure there is right directory path')"
  else
    ok "AuthUserFile aponta para $esperado"
  fi
  # Com o .htaccess ATIVO, um AuthUserFile que nao abre nao deixa ninguem entrar:
  # o Apache responde 500 ("could not open password file") a todo o diretorio,
  # inclusive para quem tem usuario - exatamente "sumiu tudo, ate o admin".
  if [ -n "$UF" ] && [ ! -f "$UF" ]; then
    ativo=""; [ -f "$INPUTDIR/www/.htaccess" ] && ativo=1; [ -n "$CGIDIR" ] && [ -f "$CGIDIR/.htaccess" ] && ativo=1
    if [ -n "$ativo" ]; then
      falta "o AuthUserFile $UF NAO EXISTE e o .htaccess esta ativo em www/ ou no cgi: o Apache responde 500 a tudo. Desative o .htaccess (mv .htaccess .htaccess.off) ate criar o arquivo"
    else
      aviso "o AuthUserFile $UF nao existe (ainda sem efeito: nao ha .htaccess ativo em www/ nem no cgi)"
    fi
  fi
fi

HU="$INPUTDIR/etc/web_config/htusers.cfg"
if [ -f "$HU" ]; then
  ok "htusers.cfg existe ($(meta "$HU"); $(grep -c . "$HU" 2>/dev/null) usuario(s))"
  web_le "$HU"; r=$?
  [ "$r" = 1 ] && falta "'$WEBU' nao le htusers.cfg: o Apache nao consegue autenticar ninguem"
  [ "$r" = 0 ] && ok "'$WEBU' le htusers.cfg"
else
  if [ -f "$INPUTDIR/www/.htaccess" ] || { [ -n "$CGIDIR" ] && [ -f "$CGIDIR/.htaccess" ]; }; then
    falta "etc/web_config/htusers.cfg nao existe e o .htaccess esta ativo: sem usuarios ninguem autentica e o Apache responde 500. O manual indica o login inicial admin/admin, o que pressupoe o arquivo; o texto consultado nao diz se ele vem com o produto ou e criado na ativacao"
  else
    aviso "etc/web_config/htusers.cfg nao existe (ainda sem efeito: nao ha .htaccess ativo). O manual indica o login inicial admin/admin, o que pressupoe o arquivo; nao diz se ele vem com o produto"
  fi
fi

# ---------------------------------------------- 4. gestao de usuarios no produto
tit "gestao de usuarios no produto (a tela 'User management')"
n1=$(grep -rIl 'htusers' "$INPUTDIR/bin" "$INPUTDIR/html" "$INPUTDIR"/*-cgi 2>/dev/null | grep -v '\.htaccess$' | wc -l | tr -d ' ')
n2=$(grep -rIil 'user management' "$INPUTDIR/bin" "$INPUTDIR/html" 2>/dev/null | wc -l | tr -d ' ')
n3=$(grep -rIl 'REMOTE_USER' "$INPUTDIR/bin" "$INPUTDIR"/*-cgi 2>/dev/null | wc -l | tr -d ' ')
echo "  arquivos de codigo que citam htusers.cfg (fora do .htaccess): $n1"
echo "  arquivos que citam 'User management': $n2"
echo "  arquivos que leem REMOTE_USER (o usuario que o Apache autenticou): $n3"
grep -rIl 'htusers' "$INPUTDIR/bin" "$INPUTDIR/html" "$INPUTDIR"/*-cgi 2>/dev/null | grep -v '\.htaccess$' | head -12 | sed "s|$INPUTDIR/|     |"
if [ "$n1" -gt 0 ] && [ "$n2" -gt 0 ]; then ok "o codigo da gestao de usuarios esta presente nesta instalacao"
else falta "nao achei codigo de gestao de usuarios (nenhuma referencia a htusers fora do .htaccess, ou a 'User management'). Indica que o recurso nao foi distribuido nesta versao ou edicao: o Apache configurado nao o cria"; fi
[ "$n3" -gt 0 ] || aviso "nenhum codigo le REMOTE_USER: o produto nao saberia quem esta logado"

# -------------------------------------------------------------- 1 e 2. Apache
tit "Apache"
HTTPD=""; for c in httpd apache2 apachectl apache2ctl; do command -v "$c" >/dev/null 2>&1 && HTTPD=$c && break; done
[ -n "$HTTPD" ] && ok "servidor web: $(command -v "$HTTPD")" || falta "nenhum httpd/apache2 no PATH"
# HTTPD_M existe para teste: substitui a saida de "httpd -M"
if [ -n "${HTTPD_M:-}" ]; then MODS=$(printf '%s\n' "$HTTPD_M")
elif [ -n "$HTTPD" ]; then MODS=$("$HTTPD" -M 2>/dev/null | awk '{print $1}')
else MODS=""; fi
tem_mod() { printf '%s\n' "$MODS" | grep -qx "$1"; }
if [ -n "$MODS" ]; then
  for m in auth_basic_module authn_file_module authz_user_module authz_core_module; do
    tem_mod "$m" && ok "modulo $m carregado" || falta "modulo $m nao aparece em '$HTTPD -M' (a autenticacao basica precisa dele)"
  done
fi
command -v getenforce >/dev/null 2>&1 && echo "     SELinux: $(getenforce 2>/dev/null)"

APACHE_CONF="${APACHE_CONF:-/etc/httpd/conf.d /etc/httpd/conf /etc/apache2/conf-enabled /etc/apache2/sites-enabled /etc/apache2/conf.d}"
CONFS=""
for d in $APACHE_CONF; do
  [ -d "$d" ] || continue
  for f in "$d"/*.conf; do
    [ -f "$f" ] && grep -qiE 'lpar2rrd|stor2rrd' "$f" 2>/dev/null && CONFS="$CONFS $f"
  done
done

# AllowOverride (em minusculas) do <Directory> $1, ou vazio se nao houver
ao_de() {
  # shellcheck disable=SC2086
  awk -v alvo="$1" '
    tolower($1) ~ /^<directory/ { d=$2; gsub(/[">]/, "", d); sub(/\/$/, "", d); dentro=(d==alvo); next }
    tolower($1) ~ /^<\/directory/ { dentro=0; next }
    dentro && tolower($1)=="allowoverride" { $1=""; print tolower($0); exit }' $CONFS 2>/dev/null
}

AO_WWW=""; AO_CGI=""
if [ -z "$CONFS" ]; then
  falta "nenhum .conf do Apache menciona lpar2rrd/stor2rrd (procurado em: $APACHE_CONF)"
else
  for f in $CONFS; do echo "  -- $f ($(meta "$f"))"; done
  # sem AuthConfig e FileInfo o Apache nao aceita as diretivas do .htaccess
  for alvo in "$INPUTDIR/www" ${CGIDIR:+"$CGIDIR"}; do
    rot="${alvo#$INPUTDIR/}"; val=$(ao_de "$alvo")
    [ "$alvo" = "$INPUTDIR/www" ] && AO_WWW="$val" || AO_CGI="$val"
    if [ -z "$val" ]; then
      falta "nao achei um <Directory \"$alvo\"> com AllowOverride no Apache (passo 1 do manual)"
    else
      case "$val" in
        *all*|*authconfig*fileinfo*|*fileinfo*authconfig*) ok "$rot: AllowOverride$val" ;;
        *) falta "$rot: AllowOverride$val - o manual exige 'AuthConfig FileInfo'" ;;
      esac
    fi
  done
  grep -hqiE '^[[:space:]]*Alias[[:space:]]+/(lpar|stor)2rrd[[:space:]]' $CONFS && ok "Alias /lpar2rrd presente" || aviso "nenhum 'Alias /lpar2rrd' nos .conf encontrados"
  grep -hqiE '^[[:space:]]*ScriptAlias[[:space:]]+/(lpar|stor)2rrd-cgi' $CONFS && ok "ScriptAlias /lpar2rrd-cgi/ presente" || aviso "nenhum 'ScriptAlias /lpar2rrd-cgi/' nos .conf encontrados"
  pid=$(cat /var/run/httpd/httpd.pid /var/run/httpd.pid /var/run/apache2/apache2.pid 2>/dev/null | head -1)
  if [ -n "$pid" ] && [ -d "/proc/$pid" ]; then
    ini=$(stat -c %Y "/proc/$pid" 2>/dev/null)
    for f in $CONFS; do
      m=$(stat -c %Y "$f" 2>/dev/null)
      [ -n "$ini" ] && [ -n "$m" ] && [ "$m" -gt "$ini" ] && falta "$f foi alterado DEPOIS de o Apache iniciar: reinicie (apachectl restart)"
    done
  else
    aviso "nao consegui ler o pid do Apache para comparar com a data dos .conf"
  fi
fi

# ------------------------------------------- o .htaccess cabe no que o Apache aceita?
# Uma diretiva que o AllowOverride nao libera, ou de um modulo que nao esta
# carregado, faz o Apache responder 500 a TODA requisicao do diretorio - o
# sintoma de "sumiu tudo, ate o admin". Cada diretiva exige uma categoria de
# AllowOverride e, em geral, um modulo.
tit "o .htaccess e aceito pelo Apache?"
if [ ! -f "$HT" ]; then
  aviso "sem html/.htaccess para analisar"
else
  # saida: diretiva|categoria|modulo ("-" quando e do nucleo)
  grep -vE '^[[:space:]]*(#|$)' "$HT" | awk '
    { d=tolower($1); a=tolower($2);
      if (d ~ /^<(files|filesmatch|limit|limitexcept|ifmodule|ifdefine|if)/) { print $1 "|(bloco)|-"; next }
      if (d=="authtype")          print $1 "|authconfig|" (a=="basic"?"auth_basic_module":(a=="digest"?"auth_digest_module":"-"))
      else if (d=="authname")     print $1 "|authconfig|-"
      else if (d=="authuserfile") print $1 "|authconfig|authn_file_module"
      else if (d=="authgroupfile")print $1 "|authconfig|authz_groupfile_module"
      else if (d=="authbasicprovider") print $1 "|authconfig|auth_basic_module"
      else if (d=="authmerging")  print $1 "|authconfig|authz_core_module"
      else if (d=="satisfy")      print $1 "|authconfig|access_compat_module"
      else if (d=="require") {
        m="authz_core_module"
        if (a=="valid-user" || a=="user") m="authz_user_module"
        else if (a=="group") m="authz_groupfile_module"
        else if (a=="ip" || a=="host") m="authz_host_module"
        print $1 " " $2 "|authconfig|" m }
      else if (d=="order" || d=="allow" || d=="deny") print $1 "|limit|access_compat_module"
      else if (d=="options")      print $1 "|options|-"
      else if (d ~ /^rewrite/)    print $1 "|fileinfo|rewrite_module"
      else if (d=="header" || d=="requestheader") print $1 "|fileinfo|headers_module"
      else if (d=="setenv" || d=="unsetenv") print $1 "|fileinfo|env_module"
      else if (d=="setenvif")     print $1 "|fileinfo|setenvif_module"
      else if (d=="errordocument") print $1 "|fileinfo|-"
      else if (d=="addtype" || d=="addhandler" || d=="addcharset" || d=="addencoding") print $1 "|fileinfo|mime_module"
      else if (d=="sethandler" || d=="forcetype") print $1 "|fileinfo|-"
      else print $1 "|?|?"
    }' | sort -u > "${TMPDIR:-/tmp}/.acl-dir.$$"
  ruins=0
  while IFS='|' read -r dir cat mod; do
    [ "$cat" = "(bloco)" ] && continue
    if [ "$cat" = "?" ]; then aviso "diretiva '$dir' no .htaccess: nao sei classificar, confira a mao"; continue; fi
    # categoria liberada nos dois diretorios?
    for par in "www:$AO_WWW" "cgi:$AO_CGI"; do
      onde=${par%%:*}; ao=${par#*:}
      [ -n "$ao" ] || continue
      case "$ao" in *all*|*"$cat"*) : ;; *)
        falta "'$dir' exige AllowOverride $cat, que $onde nao libera (AllowOverride$ao): o Apache responde 500 a todo o diretorio"; ruins=1 ;;
      esac
    done
    if [ "$mod" != "-" ] && [ -n "$MODS" ] && ! tem_mod "$mod"; then
      falta "'$dir' exige o modulo $mod, que nao esta carregado: o Apache responde 500 (Invalid command)"; ruins=1
    fi
  done < "${TMPDIR:-/tmp}/.acl-dir.$$"
  rm -f "${TMPDIR:-/tmp}/.acl-dir.$$"
  [ "$ruins" -eq 0 ] && ok "toda diretiva do .htaccess tem categoria de AllowOverride e modulo disponiveis"
fi

# ---------------------------------------------------------------- sonda HTTP
tit "o que o Apache responde agora"
if command -v curl >/dev/null 2>&1; then
  for u in http://127.0.0.1/lpar2rrd/ http://127.0.0.1/lpar2rrd-cgi/ https://127.0.0.1/lpar2rrd/; do
    c=$(curl -sk -o /dev/null -m 8 -w '%{http_code}' "$u" 2>/dev/null)
    case "$c" in
      200|301|302|401) echo "     $u -> $c" ;;
      000|"")          echo "     $u -> sem resposta" ;;
      *)               falta "$u -> $c" ;;
    esac
  done
  echo "     (401 = pede usuario e senha: o esperado depois da ativacao. 500 = erro de configuracao. 403 = permissao.)"
else
  aviso "curl ausente; teste a mao: curl -sk -o /dev/null -w '%{http_code}' http://127.0.0.1/lpar2rrd/"
fi

tit "ultimos erros do Apache sobre este assunto"
ERRLOG=""
for f in /var/log/httpd/error_log /var/log/apache2/error.log /var/log/httpd/error.log; do [ -f "$f" ] && ERRLOG=$f && break; done
[ -z "$ERRLOG" ] && ERRLOG=$(find /var -maxdepth 4 -name 'error_log' -o -maxdepth 4 -name 'error.log' 2>/dev/null | head -1)
if [ -n "$ERRLOG" ]; then
  echo "     $ERRLOG"
  tail -n 600 "$ERRLOG" 2>/dev/null | grep -iE 'htaccess|htusers|password file|AH01620|AH00526|AH01797|AH01618|AH01630|AH10105|lpar2rrd' \
    | tail -15 | cut -c1-240 | sed 's/^/     /'
else
  aviso "nao achei o error_log do Apache (find /var -name error_log)"
fi

# ------------------------------------------------------------------ resumo
tit "resumo"
echo "  ok: $OK   falta: $FALTA   avisos: $AVISO"
echo "  Envie este texto inteiro. O conteudo de htusers.cfg e de senhas nao foi lido."
