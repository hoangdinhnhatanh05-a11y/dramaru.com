-- Sao chép nguyên văn từ Supabase self-hosted (Apache-2.0, (c) Supabase):
-- https://github.com/supabase/supabase/blob/831d6302c7361c0a5115a91e953bdf084eb85330/docker/volumes/db/jwt.sql
-- Postgres chỉ chạy file này một lần, khi khởi tạo thư mục dữ liệu còn trống.

\set jwt_exp `echo "$JWT_EXP"`

ALTER DATABASE postgres SET "app.settings.jwt_exp" TO :'jwt_exp';
