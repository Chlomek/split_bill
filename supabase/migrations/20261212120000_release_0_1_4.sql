-- Publishes 0.1.4: phones on an older version show the update banner.
update public.app_release
set version = '0.1.4',
    notes = 'Přihlášení přes Google a e-mail, odhlášení, načtení účtu z QR kódu, nový název Rozdělto.',
    updated_at = now()
where id = 1;
