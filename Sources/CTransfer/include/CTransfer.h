#ifndef CTRANSFER_H
#define CTRANSFER_H
#include <stddef.h>
#include <stdint.h>
typedef struct ATRequest ATRequest;
typedef void (*ATProgress)(void *, int64_t, int64_t);

typedef enum {
    CT_PROXY_HTTP = 0,
    CT_PROXY_HTTPS = 1,
    CT_PROXY_SOCKS4 = 2,
    CT_PROXY_SOCKS5 = 3,
    CT_PROXY_SOCKS5_HOSTNAME = 4
} ct_proxy_type_t;

typedef struct {
    int enabled;
    ct_proxy_type_t type;
    const char *host;
    int port;
    const char *username;
    const char *password;
    const char *no_proxy;
    int tcp_keepalive_enabled;
    int tcp_keepidle_seconds;
    int tcp_keepintvl_seconds;
} ct_proxy_options_t;

ATRequest *at_create_pooled(const char *pool_key, const char *url, const char *user, const char *password,
                            const char *private_key, const char *passphrase, const char *fingerprint);
ATRequest *at_create(const char *url, const char *user, const char *password,
                     const char *private_key, const char *passphrase, const char *fingerprint);
void at_pool_drain_key(const char *pool_key);
void at_pool_drain_all(void);
int at_pool_idle_count(const char *pool_key);
int64_t at_pool_total_hits(void);
int64_t at_pool_total_misses(void);
void at_destroy(ATRequest *request);
void at_cancel(ATRequest *request);
int at_set_ca_bundle(ATRequest *request, const char *path);
int at_transfer_window(ATRequest *request, int64_t offset, int64_t end, int64_t total);
int at_set_speed_limit(ATRequest *request, int64_t bytes_per_sec);
int at_set_ssh_agent(ATRequest *request, int enabled);
int at_set_ftps_explicit(ATRequest *request, int enabled);
int at_set_ascii_mode(ATRequest *request, int enabled);
int at_set_ftp_active(ATRequest *request, int enabled);
int at_set_ftp_use_epsv(ATRequest *request, int enabled);
int at_set_connect_timeout(ATRequest *request, int seconds);
int at_set_proxy_options(ATRequest *request, const ct_proxy_options_t *options);
int64_t at_file_size(ATRequest *request);
int64_t at_file_time(ATRequest *request);
// mode: 0 listing, 1 download, 2 upload, 3 quote commands
int at_perform(ATRequest *request, int mode, const char *local_path, const char *commands,
               ATProgress progress, void *context);
int at_perform_raw(ATRequest *request, const char *command);
const char *at_error(ATRequest *request);
const char *at_result(ATRequest *request);
const char *at_host_key(ATRequest *request);
#endif
