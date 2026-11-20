-- Rollback for t295_07: put the original wording back (apply t296 rollback first).
update public.events
set short_description = replace(short_description, 'because a social media feed couldn''t refresh', 'because some book couldn''t refresh'),
    long_description  = replace(long_description,  'because a social media feed couldn''t refresh', 'because some book couldn''t refresh')
where id = '74702783-99a6-4731-b6da-4739b98dae3e';
