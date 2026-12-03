#include "CTransfer.h"
#include <ctype.h>
#include <curl/curl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

struct ATRequest {
    CURL *curl;
    atomic_int cancelled;
    char error[CURL_ERROR_SIZE];
    char *result;
    size_t length;
    char *host_key;
    char *fingerprint;
    ATProgress progress;
    void *context;
    int64_t offset;
    int64_t range_end;
    int64_t expected_total;
    int window;
    int is_sftp;
    int ascii_mode;
};
static pthread_once_t initialized = PTHREAD_ONCE_INIT;
static void initialize(void) { curl_global_init(CURL_GLOBAL_DEFAULT); }
static size_t collect(char *data, size_t size, size_t count, void *ctx) {
    ATRequest *r = ctx;
    size_t n = size * count;
    if (n > 32 * 1024 * 1024 || r->length > 32 * 1024 * 1024 - n) return 0;
    char *p = realloc(r->result, r->length + n + 1);
    if (!p) return 0;
    r->result = p;
    memcpy(p + r->length, data, n);
    r->length += n;
    p[r->length] = 0;
    return n;
}
static int progress(void *ctx, curl_off_t dt, curl_off_t dn, curl_off_t ut, curl_off_t un) {
    ATRequest *r = ctx;
    if (r->progress) {
        int64_t completed = (int64_t)(dn + un) + (r->window ? r->offset : 0);
        int64_t total = (int64_t)(dt + ut) + (r->window && (dt + ut > 0) ? r->offset : (r->expected_total > 0 ? r->expected_total : 0));
        r->progress(r->context, completed, total);
    }
    return atomic_load(&r->cancelled);
}
static int seek_upload(void *ctx, curl_off_t offset, int origin) {
    return fseeko(ctx, (off_t)offset, origin) == 0 ? CURL_SEEKFUNC_OK : CURL_SEEKFUNC_FAIL;
}
static int hostkey(void *ctx, int type, const char *key, size_t length) {
    (void)type;
    ATRequest *r = ctx;
    free(r->host_key);
    static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    size_t encoded_length = 4 * ((length + 2) / 3);
    r->host_key = malloc(encoded_length + 1);
    if (!r->host_key) return CURLE_OUT_OF_MEMORY;
    for (size_t i = 0, j = 0; i < length; i += 3) {
        unsigned a = (unsigned char)key[i];
        unsigned b = i + 1 < length ? (unsigned char)key[i+1] : 0;
        unsigned c = i + 2 < length ? (unsigned char)key[i+2] : 0;
        r->host_key[j++] = alphabet[a >> 2];
        r->host_key[j++] = alphabet[((a & 3) << 4) | (b >> 4)];
        r->host_key[j++] = i + 1 < length ? alphabet[((b & 15) << 2) | (c >> 6)] : '=';
        r->host_key[j++] = i + 2 < length ? alphabet[c & 63] : '=';
    }
    r->host_key[encoded_length] = 0;
    if (r->fingerprint && strcmp(r->fingerprint, r->host_key) == 0) return CURLKHMATCH_OK;
    return CURLKHMATCH_MISMATCH;
}
ATRequest *at_create(const char *url, const char *user, const char *password,
                    const char *key, const char *passphrase, const char *fingerprint) {
    pthread_once(&initialized, initialize);
    ATRequest *r = calloc(1, sizeof(*r));
    if (!r) return NULL;
    atomic_init(&r->cancelled, 0);
    r->curl = curl_easy_init();
    if (!r->curl) { free(r); return NULL; }
    if (fingerprint && *fingerprint) r->fingerprint = strdup(fingerprint);
    curl_easy_setopt(r->curl, CURLOPT_URL, url);
    curl_easy_setopt(r->curl, CURLOPT_USERNAME, user);
    curl_easy_setopt(r->curl, CURLOPT_PASSWORD, password);
    curl_easy_setopt(r->curl, CURLOPT_ERRORBUFFER, r->error);
    curl_easy_setopt(r->curl, CURLOPT_CONNECTTIMEOUT, 15L);
    curl_easy_setopt(r->curl, CURLOPT_LOW_SPEED_LIMIT, 1L);
    curl_easy_setopt(r->curl, CURLOPT_LOW_SPEED_TIME, 30L);
    curl_easy_setopt(r->curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(r->curl, CURLOPT_NOPROGRESS, 0L);
    curl_easy_setopt(r->curl, CURLOPT_XFERINFOFUNCTION, progress);
    curl_easy_setopt(r->curl, CURLOPT_XFERINFODATA, r);
    curl_easy_setopt(r->curl, CURLOPT_PROTOCOLS_STR, "ftp,ftps,sftp");
    curl_easy_setopt(r->curl, CURLOPT_PROXY, "");
    curl_easy_setopt(r->curl, CURLOPT_FILETIME, 1L);
    if (url && strncmp(url, "sftp:", 5) == 0) {
        r->is_sftp = 1;
        curl_easy_setopt(r->curl, CURLOPT_SSH_HOSTKEYFUNCTION, hostkey);
        curl_easy_setopt(r->curl, CURLOPT_SSH_HOSTKEYDATA, r);
        if (key && *key) {
            curl_easy_setopt(r->curl, CURLOPT_SSH_PRIVATE_KEYFILE, key);
            curl_easy_setopt(r->curl, CURLOPT_KEYPASSWD, passphrase);
            curl_easy_setopt(r->curl, CURLOPT_SSH_AUTH_TYPES, CURLSSH_AUTH_PUBLICKEY);
        } else curl_easy_setopt(r->curl, CURLOPT_SSH_AUTH_TYPES, CURLSSH_AUTH_PASSWORD);
    } else if (url && (strncmp(url, "ftp:", 4) == 0 || strncmp(url, "ftps:", 5) == 0)) {
        curl_easy_setopt(r->curl, CURLOPT_FTP_SKIP_PASV_IP, 1L);
        curl_easy_setopt(r->curl, CURLOPT_FTP_RESPONSE_TIMEOUT, 30L);
    }
    return r;
}
void at_cancel(ATRequest *r) { atomic_store(&r->cancelled, 1); }
int at_set_ca_bundle(ATRequest *r, const char *path) {
    if (!r || !path || !*path) return CURLE_BAD_FUNCTION_ARGUMENT;
    return curl_easy_setopt(r->curl, CURLOPT_CAINFO, path);
}
void at_destroy(ATRequest *r) {
    if (!r) return;
    curl_easy_cleanup(r->curl);
    free(r->result); free(r->host_key); free(r->fingerprint); free(r);
}
int at_transfer_window(ATRequest *r, int64_t offset, int64_t end, int64_t total) {
    if (!r) return CURLE_BAD_FUNCTION_ARGUMENT;
    if (offset < 0 || (end >= 0 && end < offset) || (total >= 0 && offset > total)) return CURLE_BAD_FUNCTION_ARGUMENT;
    r->window = 1;
    r->offset = offset;
    r->range_end = end;
    r->expected_total = total;
    if (end >= 0) {
        char range[80];
        snprintf(range, sizeof(range), "%lld-%lld", (long long)offset, (long long)end);
        return curl_easy_setopt(r->curl, CURLOPT_RANGE, range);
    }
    return curl_easy_setopt(r->curl, CURLOPT_RESUME_FROM_LARGE, (curl_off_t)offset);
}
int at_set_speed_limit(ATRequest *r, int64_t bytes_per_sec) {
    if (!r || bytes_per_sec < 0) return CURLE_BAD_FUNCTION_ARGUMENT;
    CURLcode c1 = curl_easy_setopt(r->curl, CURLOPT_MAX_SEND_SPEED_LARGE, (curl_off_t)bytes_per_sec);
    if (c1 != CURLE_OK) return c1;
    return curl_easy_setopt(r->curl, CURLOPT_MAX_RECV_SPEED_LARGE, (curl_off_t)bytes_per_sec);
}
int at_set_ssh_agent(ATRequest *r, int enabled) {
    if (!r) return CURLE_BAD_FUNCTION_ARGUMENT;
    if (enabled) {
        return curl_easy_setopt(r->curl, CURLOPT_SSH_AUTH_TYPES,
                                (long)(CURLSSH_AUTH_AGENT | CURLSSH_AUTH_PUBLICKEY | CURLSSH_AUTH_PASSWORD));
    }
    return CURLE_OK;
}
int at_set_ftps_explicit(ATRequest *r, int enabled) {
    if (!r) return CURLE_BAD_FUNCTION_ARGUMENT;
    if (enabled != 0) {
        CURLcode c1 = curl_easy_setopt(r->curl, CURLOPT_USE_SSL, (long)CURLUSESSL_ALL);
        if (c1 != CURLE_OK) return c1;
        return curl_easy_setopt(r->curl, CURLOPT_FTPSSLAUTH, (long)CURLFTPAUTH_TLS);
    }
    return CURLE_OK;
}
int at_set_ascii_mode(ATRequest *r, int enabled) {
    if (!r) return CURLE_BAD_FUNCTION_ARGUMENT;
    r->ascii_mode = enabled ? 1 : 0;
    return curl_easy_setopt(r->curl, CURLOPT_TRANSFERTEXT, enabled ? 1L : 0L);
}
int at_set_ftp_active(ATRequest *r, int enabled) {
    if (!r) return CURLE_BAD_FUNCTION_ARGUMENT;
    return curl_easy_setopt(r->curl, CURLOPT_FTPPORT, enabled ? "-" : NULL);
}
int at_set_ftp_use_epsv(ATRequest *r, int enabled) {
    if (!r) return CURLE_BAD_FUNCTION_ARGUMENT;
    return curl_easy_setopt(r->curl, CURLOPT_FTP_USE_EPSV, enabled ? 1L : 0L);
}
int at_set_connect_timeout(ATRequest *r, int seconds) {
    if (!r) return CURLE_BAD_FUNCTION_ARGUMENT;
    long clamped = seconds < 5 ? 5L : (seconds > 120 ? 120L : (long)seconds);
    return curl_easy_setopt(r->curl, CURLOPT_CONNECTTIMEOUT, clamped);
}
static int map_proxy_type(ct_proxy_type_t type, long *out_curl_type) {
    switch (type) {
        case CT_PROXY_HTTP:
            *out_curl_type = (long)CURLPROXY_HTTP;
            return 1;
        case CT_PROXY_HTTPS:
            *out_curl_type = (long)CURLPROXY_HTTPS;
            return 1;
        case CT_PROXY_SOCKS4:
            *out_curl_type = (long)CURLPROXY_SOCKS4;
            return 1;
        case CT_PROXY_SOCKS5:
            *out_curl_type = (long)CURLPROXY_SOCKS5;
            return 1;
        case CT_PROXY_SOCKS5_HOSTNAME:
            *out_curl_type = (long)CURLPROXY_SOCKS5_HOSTNAME;
            return 1;
    }
    return 0;
}
int at_set_proxy_options(ATRequest *r, const ct_proxy_options_t *options) {
    if (!r || !options) return CURLE_BAD_FUNCTION_ARGUMENT;

    CURLcode code = CURLE_OK;
    if (options->enabled) {
        if (!options->host || !*options->host) return CURLE_BAD_FUNCTION_ARGUMENT;
        if (options->port < 0 || options->port > 65535) return CURLE_BAD_FUNCTION_ARGUMENT;

        long curl_proxy_type = (long)CURLPROXY_HTTP;
        if (!map_proxy_type(options->type, &curl_proxy_type)) return CURLE_BAD_FUNCTION_ARGUMENT;

        code = curl_easy_setopt(r->curl, CURLOPT_PROXYTYPE, curl_proxy_type);
        if (code != CURLE_OK) return code;

        code = curl_easy_setopt(r->curl, CURLOPT_PROXY, options->host);
        if (code != CURLE_OK) return code;

        code = curl_easy_setopt(r->curl, CURLOPT_PROXYPORT, options->port > 0 ? (long)options->port : 0L);
        if (code != CURLE_OK) return code;

        const char *proxy_user = (options->username && *options->username) ? options->username : NULL;
        const char *proxy_pass = (options->password && *options->password) ? options->password : NULL;
        code = curl_easy_setopt(r->curl, CURLOPT_PROXYUSERNAME, proxy_user);
        if (code != CURLE_OK) return code;
        code = curl_easy_setopt(r->curl, CURLOPT_PROXYPASSWORD, proxy_pass);
        if (code != CURLE_OK) return code;

        const char *no_proxy = (options->no_proxy && *options->no_proxy) ? options->no_proxy : NULL;
        code = curl_easy_setopt(r->curl, CURLOPT_NOPROXY, no_proxy);
        if (code != CURLE_OK) return code;
    } else {
        code = curl_easy_setopt(r->curl, CURLOPT_PROXY, "");
        if (code != CURLE_OK) return code;
        code = curl_easy_setopt(r->curl, CURLOPT_PROXYPORT, 0L);
        if (code != CURLE_OK) return code;
        code = curl_easy_setopt(r->curl, CURLOPT_PROXYUSERNAME, NULL);
        if (code != CURLE_OK) return code;
        code = curl_easy_setopt(r->curl, CURLOPT_PROXYPASSWORD, NULL);
        if (code != CURLE_OK) return code;
        code = curl_easy_setopt(r->curl, CURLOPT_NOPROXY, NULL);
        if (code != CURLE_OK) return code;
    }

    if (options->tcp_keepalive_enabled) {
        code = curl_easy_setopt(r->curl, CURLOPT_TCP_KEEPALIVE, 1L);
        if (code != CURLE_OK) return code;
        if (options->tcp_keepidle_seconds > 0) {
            code = curl_easy_setopt(r->curl, CURLOPT_TCP_KEEPIDLE, (long)options->tcp_keepidle_seconds);
            if (code != CURLE_OK) return code;
        }
        if (options->tcp_keepintvl_seconds > 0) {
            code = curl_easy_setopt(r->curl, CURLOPT_TCP_KEEPINTVL, (long)options->tcp_keepintvl_seconds);
            if (code != CURLE_OK) return code;
        }
    } else {
        code = curl_easy_setopt(r->curl, CURLOPT_TCP_KEEPALIVE, 0L);
        if (code != CURLE_OK) return code;
    }

    return CURLE_OK;
}
int64_t at_file_size(ATRequest *r) {
    if (!r) return -1;
    curl_off_t size = -1;
    curl_easy_getinfo(r->curl, CURLINFO_CONTENT_LENGTH_DOWNLOAD_T, &size);
    return size;
}
int64_t at_file_time(ATRequest *r) {
    if (!r) return -1;
    curl_off_t time = -1;
    curl_easy_getinfo(r->curl, CURLINFO_FILETIME_T, &time);
    return time;
}
int at_perform(ATRequest *r, int mode, const char *local, const char *commands, ATProgress p, void *ctx) {
    r->progress = p; r->context = ctx;
    FILE *f = NULL;
    struct curl_slist *quotes = NULL;
    if (mode == 0) {
        curl_easy_setopt(r->curl, CURLOPT_WRITEFUNCTION, collect);
        curl_easy_setopt(r->curl, CURLOPT_WRITEDATA, r);
    } else if (mode == 1 || mode == 2) {
        if (mode == 1) {
            if (r->window && r->offset > 0) {
                f = fopen(local, "r+b");
                if (!f) f = fopen(local, "wb");
                if (f && fseeko(f, (off_t)r->offset, SEEK_SET) != 0) {
                    fclose(f);
                    f = NULL;
                }
            } else {
                f = fopen(local, "wbx");
            }
        } else {
            f = fopen(local, "rb");
            if (f && r->window && r->offset > 0) {
                if (fseeko(f, (off_t)r->offset, SEEK_SET) != 0) {
                    fclose(f);
                    f = NULL;
                }
            }
        }
        if (!f) { snprintf(r->error, sizeof(r->error), "Cannot open local transfer file"); return CURLE_READ_ERROR; }
        if (mode == 1) curl_easy_setopt(r->curl, CURLOPT_WRITEDATA, f);
        else {
            struct stat st;
            if (fstat(fileno(f), &st) != 0) { fclose(f); return CURLE_READ_ERROR; }
            curl_easy_setopt(r->curl, CURLOPT_UPLOAD, 1L);
            curl_easy_setopt(r->curl, CURLOPT_READDATA, f);
            curl_easy_setopt(r->curl, CURLOPT_SEEKFUNCTION, seek_upload);
            curl_easy_setopt(r->curl, CURLOPT_SEEKDATA, (void *)f);
            // When CURLOPT_RESUME_FROM_LARGE is set, libcurl internally subtracts offset from
            // CURLOPT_INFILESIZE_LARGE; keep st.st_size for binary uploads and omit for ASCII
            // mode where LF->CRLF translation alters the wire byte count.
            if (!r->ascii_mode) {
                curl_easy_setopt(r->curl, CURLOPT_INFILESIZE_LARGE, (curl_off_t)st.st_size);
            }
            curl_easy_setopt(r->curl, CURLOPT_WRITEFUNCTION, collect);
            curl_easy_setopt(r->curl, CURLOPT_WRITEDATA, r);
        }
    } else {
        char *copy = strdup(commands);
        char *save = NULL;
        for (char *line = strtok_r(copy, "\n", &save); line; line = strtok_r(NULL, "\n", &save)) quotes = curl_slist_append(quotes, line);
        free(copy);
        curl_easy_setopt(r->curl, CURLOPT_QUOTE, quotes);
        curl_easy_setopt(r->curl, CURLOPT_NOBODY, 1L);
        curl_easy_setopt(r->curl, CURLOPT_WRITEFUNCTION, collect);
        curl_easy_setopt(r->curl, CURLOPT_WRITEDATA, r);
    }
    CURLcode code = curl_easy_perform(r->curl);
    if (f && fclose(f) != 0 && code == CURLE_OK) { snprintf(r->error, sizeof(r->error), "Cannot flush local file"); code = CURLE_WRITE_ERROR; }
    curl_slist_free_all(quotes);
    if (code != CURLE_OK && !r->error[0]) snprintf(r->error, sizeof(r->error), "%s", curl_easy_strerror(code));
    return code;
}
static int is_ftp_data_command(const char *cmd) {
    while (*cmd && isspace((unsigned char)*cmd)) cmd++;
    const char *verbs[] = {"LIST", "NLST", "MLSD"};
    for (size_t i = 0; i < sizeof(verbs) / sizeof(verbs[0]); i++) {
        size_t len = strlen(verbs[i]);
        if (strncasecmp(cmd, verbs[i], len) == 0 && (cmd[len] == '\0' || isspace((unsigned char)cmd[len]))) {
            return 1;
        }
    }
    return 0;
}
int at_perform_raw(ATRequest *r, const char *command) {
    if (!r || !command || !*command) return CURLE_BAD_FUNCTION_ARGUMENT;
    free(r->result);
    r->result = NULL;
    r->length = 0;
    r->error[0] = 0;

    struct curl_slist *quotes = NULL;
    curl_easy_setopt(r->curl, CURLOPT_HEADERFUNCTION, collect);
    curl_easy_setopt(r->curl, CURLOPT_HEADERDATA, r);
    curl_easy_setopt(r->curl, CURLOPT_WRITEFUNCTION, collect);
    curl_easy_setopt(r->curl, CURLOPT_WRITEDATA, r);

    if (!r->is_sftp && is_ftp_data_command(command)) {
        curl_easy_setopt(r->curl, CURLOPT_QUOTE, NULL);
        curl_easy_setopt(r->curl, CURLOPT_NOBODY, 0L);
        curl_easy_setopt(r->curl, CURLOPT_CUSTOMREQUEST, command);
    } else {
        char *copy = strdup(command);
        if (!copy) return CURLE_OUT_OF_MEMORY;
        char *save = NULL;
        for (char *line = strtok_r(copy, "\r\n", &save); line; line = strtok_r(NULL, "\r\n", &save)) {
            while (*line && isspace((unsigned char)*line)) line++;
            if (*line) quotes = curl_slist_append(quotes, line);
        }
        free(copy);
        if (!quotes) return CURLE_BAD_FUNCTION_ARGUMENT;
        curl_easy_setopt(r->curl, CURLOPT_CUSTOMREQUEST, NULL);
        curl_easy_setopt(r->curl, CURLOPT_QUOTE, quotes);
        curl_easy_setopt(r->curl, CURLOPT_NOBODY, 1L);
    }

    CURLcode code = curl_easy_perform(r->curl);
    curl_slist_free_all(quotes);
    if (code != CURLE_OK && !r->error[0]) snprintf(r->error, sizeof(r->error), "%s", curl_easy_strerror(code));
    return code;
}
const char *at_error(ATRequest *r) { return r->error; }
const char *at_result(ATRequest *r) { return r->result ? r->result : ""; }
const char *at_host_key(ATRequest *r) { return r->host_key ? r->host_key : ""; }
