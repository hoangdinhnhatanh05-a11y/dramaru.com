-- Luật bảo vệ người tiêu dùng (sửa đổi 168-ФЗ, hiệu lực 01.03.2026): thông tin cho người mua phải
-- bằng tiếng Nga; chữ Latinh "VIP" không có trong từ điển chuẩn, «ВИП» thì có.
-- Tên gói cũng là dòng hàng trên hóa đơn 54-ФЗ của T-Kassa (tkassa-init lấy title của sản phẩm).
update public.store_products set
  title = 'ВИП-доступ на 7 дней',
  description = 'Все серии всех сериалов на 7 дней'
where id = 'vip_week';

update public.store_products set
  title = 'ВИП-доступ на 30 дней',
  description = 'Все серии всех сериалов на 30 дней'
where id = 'vip_month';

update public.store_products set
  title = 'ВИП-доступ на 365 дней',
  description = 'Все серии всех сериалов на 365 дней'
where id = 'vip_year';
