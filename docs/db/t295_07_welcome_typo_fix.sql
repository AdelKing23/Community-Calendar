-- t295_07 (approved by Isaac, t295): fix the typo in the main "Welcome to Coast Calendar" listing. APPLIED to live 20 Nov 2026.
update public.events
set short_description = replace(short_description, 'because some book couldn''t refresh', 'because a social media feed couldn''t refresh'),
    long_description  = replace(long_description,  'because some book couldn''t refresh', 'because a social media feed couldn''t refresh')
where id = '74702783-99a6-4731-b6da-4739b98dae3e'
returning id, position('some book' in long_description) as typo_left, position('social media feed' in long_description) > 0 as fixed;
