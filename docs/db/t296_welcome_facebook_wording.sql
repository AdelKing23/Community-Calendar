-- t296 (Isaac): hint at a crowded Facebook feed in the main "Welcome to Coast Calendar" listing. APPLIED to live 20 Nov 2026.
update public.events
set short_description = replace(short_description, 'without missing out because a social media feed couldn''t refresh and show you that post you saw last night.', 'without missing out because that post you saw last night got lost in a busy Facebook feed.'),
    long_description  = replace(long_description,  'without missing out because a social media feed couldn''t refresh and show you that post you saw last night.', 'without missing out because that post you saw last night got lost in a busy Facebook feed.')
where id = '74702783-99a6-4731-b6da-4739b98dae3e'
returning id, position('busy Facebook feed' in short_description) > 0 as short_ok, position('busy Facebook feed' in long_description) > 0 as long_ok, position('social media feed' in long_description) as old_left;
