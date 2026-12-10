# Coach OS public site

Static landing page, privacy policy and terms at https://coachos.georgenijo.com.
Garmin's developer-program application asks for a website and privacy policy; this is it.

Hosting (opti): nginx serves `/var/www/coachos.georgenijo.com` on `127.0.0.1:8601`
(`/etc/nginx/sites-available/coachos`, `try_files $uri $uri.html`), and the shared
Cloudflare Tunnel `opti-murmur` routes `coachos.georgenijo.com` to it (no Cloudflare Access).

Deploy a change:

```sh
tar -C site/coachos --exclude README.md -cf - . | fleet exec opti \
  'sudo tar -C /var/www/coachos.georgenijo.com -xf - && sudo chmod -R a+rX /var/www/coachos.georgenijo.com'
```

Keep the privacy policy true to what the app does: update it when data sources,
AI providers or credential handling change.
