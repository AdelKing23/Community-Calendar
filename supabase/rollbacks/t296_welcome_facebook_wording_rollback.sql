-- Rollback for t296: back to the t295 wording. (Original pre-t295 wording: then run t295_07_welcome_typo_fix_rollback.sql.)
update public.events
set short_description = replace(short_description, 'without missing out because that post you saw last night got lost in a busy Facebook feed.', 'without missing out because a social media feed couldn''t refresh and show you that post you saw last night.'),
    long_description  = replace(long_description,  'without missing out because that post you saw last night got lost in a busy Facebook feed.', 'without missing out because a social media feed couldn''t refresh and show you that post you saw last night.')
where id = '74702783-99a6-4731-b6da-4739b98dae3e';
