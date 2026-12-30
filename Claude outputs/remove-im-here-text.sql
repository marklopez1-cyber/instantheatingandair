-- Instant Heating and Air: remove Jennifer's "I'm here" reply (Nov 30, 2026) from the shared inbox.
-- It was meant for Mark only. This permanently deletes that one message record.
delete from public.messages
 where id = '8cd1a7d6-b62b-4a94-a270-848efa50e35f'
   and company_id = '6d06f776-a496-4c18-aa0a-66c7308c63ec'
   and direction = 'inbound'
   and from_number = '+12103239157';

-- Check (should return no rows)
select id, created_at, left(body, 40) from public.messages where id = '8cd1a7d6-b62b-4a94-a270-848efa50e35f';
