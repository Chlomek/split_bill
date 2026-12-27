-- Publishes 0.1.5: phones on an older version show the update banner.
update public.app_release
set version = '0.1.5',
    notes = 'Vylepšení uvnitř aplikace a novější skener účtenek.',
    updated_at = now()
where id = 1;
