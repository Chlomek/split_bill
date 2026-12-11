-- Where the "Stáhnout" button of the update banner points (Google Drive,
-- shared with "anyone with the link"). Replace the file's contents with
-- Drive's "Manage versions" to keep this link for every release.
update public.app_release
set url = 'https://drive.google.com/file/d/1xz_PzrGmjO0UbVr209nRZjGdniUp22Gz/view?usp=sharing',
    updated_at = now()
where id = 1;
