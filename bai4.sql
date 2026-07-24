CREATE TABLE KhachHang
(

    id         SERIAL PRIMARY KEY,

    ma_kh      VARCHAR(20) UNIQUE NOT NULL,

    ho_ten     VARCHAR(100)       NOT NULL,

    so_du_tong DECIMAL(15, 2) DEFAULT 0.00, -- Tổng số dư từ tất cả tài khoản

    trang_thai VARCHAR(20)    DEFAULT 'ACTIVE',

    created_at TIMESTAMP      DEFAULT NOW()

);

CREATE TABLE TaiKhoan
(

    id            SERIAL PRIMARY KEY,

    ma_tk         VARCHAR(20) UNIQUE NOT NULL,

    khach_hang_id INTEGER REFERENCES KhachHang (id),

    so_du         DECIMAL(15, 2) DEFAULT 0.00,

    loai_tk       VARCHAR(50)    DEFAULT 'THUONG', -- 'THUONG', 'TIET_KIEM'

    trang_thai    VARCHAR(20)    DEFAULT 'ACTIVE',

    created_at    TIMESTAMP      DEFAULT NOW()

);

-- Bảng giao dịch (20 triệu records)

CREATE TABLE GiaoDich
(

    id                SERIAL PRIMARY KEY,

    ma_gd             VARCHAR(30) UNIQUE NOT NULL,

    tai_khoan_id      INTEGER REFERENCES TaiKhoan (id),

    loai_gd           VARCHAR(20)        NOT NULL, -- 'CHUYEN_TIEN', 'RUT_TIEN', 'GUI_TIEN', 'TRA_LAI'

    so_tien           DECIMAL(15, 2)     NOT NULL,

    tai_khoan_doi_tac INTEGER,                     -- Dùng cho chuyển tiền

    noi_dung          TEXT,

    trang_thai        VARCHAR(20) DEFAULT 'PENDING',

    created_at        TIMESTAMP   DEFAULT NOW()

);

-- Bảng lịch sử số dư

CREATE TABLE LichSuSoDu
(

    id           SERIAL PRIMARY KEY,

    tai_khoan_id INTEGER REFERENCES TaiKhoan (id),

    so_du_truoc  DECIMAL(15, 2),

    so_du_sau    DECIMAL(15, 2),

    thoi_gian    TIMESTAMP DEFAULT NOW()

);

-- Bảng lưu log lỗi hệ thống (Dành cho Phần 5)

CREATE TABLE Error_Logs
(

    id             SERIAL PRIMARY KEY,

    procedure_name VARCHAR(100),

    error_message  TEXT,

    error_time     TIMESTAMP DEFAULT NOW()

);

INSERT INTO KhachHang (ma_kh, ho_ten, so_du_tong)
SELECT
    'KH' || LPAD(i::TEXT, 5, '0'),
    'Khach hang ' || i,
    0
FROM generate_series(1,500) AS i;

INSERT INTO TaiKhoan
(ma_tk,
 khach_hang_id,
 so_du,
 loai_tk)
SELECT 'TK' || LPAD((row_number() OVER ())::TEXT, 6, '0'),
       id,
       CASE
           WHEN id % 5 = 0 THEN 50000000
           WHEN id % 3 = 0 THEN 10000000
           ELSE 3000000
           END,
       CASE
           WHEN id % 2 = 0 THEN 'THUONG'
           ELSE 'TIET_KIEM'
           END
FROM KhachHang, generate_series(1, 2);

UPDATE KhachHang kh
SET so_du_tong =
        (
            SELECT COALESCE(SUM(so_du),0)
            FROM TaiKhoan tk
            WHERE tk.khach_hang_id = kh.id
        );

INSERT INTO GiaoDich
(
    ma_gd,
    tai_khoan_id,
    loai_gd,
    so_tien,
    trang_thai,
    noi_dung
)
SELECT
    'GD' || LPAD(i::TEXT, 8, '0'),
    (random()*999 + 1)::INT,
    CASE
        WHEN i % 3 = 0 THEN 'GUI_TIEN'
        WHEN i % 3 = 1 THEN 'RUT_TIEN'
        ELSE 'CHUYEN_TIEN'
        END,
    (random()*10000000)::DECIMAL(15,2),
    'SUCCESS',
    'Giao dich test'
FROM generate_series(1,5000) i;

--1.1. Procedure Chuyển tiền (chuyen_tien)
CREATE OR REPLACE PROCEDURE chuyen_tien(
    tkgui varchar,
    tknhan varchar,
    sotien numeric,
    noidung text
)
    LANGUAGE plpgsql
AS
$$
DECLARE
    v_count      numeric;
    v_status     text;

    -- Tài khoản gửi
    v_so_du_gui  DECIMAL(15, 2);
    v_kh_gui     INT;
    v_id_gui     INT;

    -- Tài khoản nhận
    v_so_du_nhan DECIMAL(15, 2);
    v_kh_nhan    INT;
    v_id_nhan    INT;

BEGIN

    --1. số tiền chuyển phải lớn hơn 0
    IF sotien <= 0 THEN
        RAISE EXCEPTION 'Số tiền chuyển không hợp lệ';
    END IF;


    --2. kiểm tra tài khoản gửi tồn tại
    SELECT COUNT(id)
    INTO v_count
    FROM TaiKhoan
    WHERE ma_tk = tkgui;

    IF v_count = 0 THEN
        RAISE EXCEPTION 'Tài khoản gửi không tồn tại';
    END IF;


    --3. kiểm tra tài khoản nhận tồn tại
    SELECT COUNT(id)
    INTO v_count
    FROM TaiKhoan
    WHERE ma_tk = tknhan;

    IF v_count = 0 THEN
        RAISE EXCEPTION 'Tài khoản nhận không tồn tại';
    END IF;


    --4. lấy thông tin tài khoản gửi
    SELECT id, so_du, khach_hang_id
    INTO v_id_gui, v_so_du_gui, v_kh_gui
    FROM TaiKhoan
    WHERE ma_tk = tkgui;


    --5. lấy thông tin tài khoản nhận
    SELECT id, so_du, khach_hang_id
    INTO v_id_nhan, v_so_du_nhan, v_kh_nhan
    FROM TaiKhoan
    WHERE ma_tk = tknhan;


    --6. kiểm tra trạng thái
    SELECT trang_thai
    INTO v_status
    FROM TaiKhoan
    WHERE ma_tk = tkgui;

    IF v_status <> 'ACTIVE' THEN
        RAISE EXCEPTION 'Tài khoản gửi bị khóa';
    END IF;


    SELECT trang_thai
    INTO v_status
    FROM TaiKhoan
    WHERE ma_tk = tknhan;

    IF v_status <> 'ACTIVE' THEN
        RAISE EXCEPTION 'Tài khoản nhận bị khóa';
    END IF;


    --7. kiểm tra số dư
    IF v_so_du_gui < sotien THEN
        RAISE EXCEPTION 'Số dư không đủ';
    END IF;


    --8. cập nhật số dư 2 tài khoản
    UPDATE TaiKhoan
    SET so_du = so_du - sotien
    WHERE ma_tk = tkgui;


    UPDATE TaiKhoan
    SET so_du = so_du + sotien
    WHERE ma_tk = tknhan;


    --9. đồng bộ số dư khách hàng gửi
    UPDATE KhachHang
    SET so_du_tong =
            (SELECT SUM(so_du)
             FROM TaiKhoan
             WHERE khach_hang_id = v_kh_gui)
    WHERE id = v_kh_gui;


    --10. đồng bộ số dư khách hàng nhận
    UPDATE KhachHang
    SET so_du_tong =
            (SELECT SUM(so_du)
             FROM TaiKhoan
             WHERE khach_hang_id = v_kh_nhan)
    WHERE id = v_kh_nhan;


    --11. ghi lịch sử số dư người gửi
    INSERT INTO LichSuSoDu
    (tai_khoan_id,
     so_du_truoc,
     so_du_sau)
    VALUES (v_id_gui,
            v_so_du_gui,
            v_so_du_gui - sotien);


    --12. ghi lịch sử số dư người nhận
    INSERT INTO LichSuSoDu
    (tai_khoan_id,
     so_du_truoc,
     so_du_sau)
    VALUES (v_id_nhan,
            v_so_du_nhan,
            v_so_du_nhan + sotien);


    --13. ghi giao dịch
    INSERT INTO GiaoDich
    (ma_gd,
     tai_khoan_id,
     loai_gd,
     so_tien,
     tai_khoan_doi_tac,
     noi_dung,
     trang_thai)
    VALUES (CONCAT('GD', EXTRACT(EPOCH FROM NOW())::BIGINT),
            v_id_gui,
            'CHUYEN_TIEN',
            sotien,
            v_id_nhan,
            noidung,
            'SUCCESS');

END;
$$;
create or replace procedure rut_tien(
    matk varchar(50),
    sotien decimal(15,2)
)
language plpgsql
as $$
    declare
    v_status text;
    v_so_du decimal(15,2);
    v_khach_hang_id int;
    v_tai_khoan_id int;
begin
        --1. kiểm tra active
        select trang_thai into v_status from TaiKhoan where ma_tk = matk;
        if v_status <> 'ACTIVE' then
            raise exception 'tài khoản bị khóa';
        end if;
        --2. số tiền rút phải hợp lệ
        select so_du into v_so_du from TaiKhoan where ma_tk = matk;
        if v_so_du < sotien then
            raise exception 'Số dư không đủ';
        end if;
        --3. đồng bộ tổng số dư
        select khach_hang_id into v_khach_hang_id from TaiKhoan where ma_tk = matk;
        update KhachHang
        set so_du_tong = (select SUM(so_du)
                          from TaiKhoan
                          where khach_hang_id = v_khach_hang_id)
        where id = v_khach_hang_id;
        --ghi nhan lich su
        select id into v_tai_khoan_id from TaiKhoan where ma_tk = matk;
        insert into LichSuSoDu(tai_khoan_id,so_du_truoc,so_du_sau)
        values
        (v_tai_khoan_id,v_so_du,v_so_du - sotien);

        -- ghi nhan giao dich
        insert into GiaoDich(ma_gd,tai_khoan_id,loai_gd,so_tien,tai_khoan_doi_tac,noi_dung,trang_thai)
        values (CONCAT('GD', EXTRACT(EPOCH FROM NOW())::BIGINT),
                v_tai_khoan_id,
                'RUT_TIEN',
                sotien,
                NULL,
                'Rút tiền',
                'SUCCESS');
end;
$$;


--test chuyển tiền
CALL chuyen_tien('TK000001','TK000002',500000,'Chuyen tien test');
SELECT * FROM TaiKhoan
WHERE ma_tk IN ('TK000001','TK000002');
SELECT * FROM LichSuSoDu;
SELECT * FROM GiaoDich;

--test rút tiền
call rut_tien('TK000001',1000000);
SELECT * FROM TaiKhoan WHERE ma_tk='TK000001';
SELECT * FROM LichSuSoDu;

--2.1. Procedure lấy thông tin (thong_tin_tai_khoan)
create or replace procedure thong_tin_tai_khoan(
    in matk varchar,
    out v_ten_kh varchar(100),
    out v_so_du decimal(15,2),
    out v_tong_giao_dich int
)
language plpgsql
as $$
begin
        --kiểm tra tài khoản cso tồn tại
        if not exists(
            select 1
            from TaiKhoan
            where ma_tk = matk
        ) then raise exception 'tài khoản không tồn tại';
        end if;

        --lấy họ tên và số dư
        select kh.ho_ten, tk.so_du
        into v_ten_kh, v_so_du
        from TaiKhoan as tk
        join KhachHang as kh on kh.id= tk.khach_hang_id
        where tk.ma_tk = matk;

        --lấy tổng giao dịch
        select COUNT(*)
        into v_tong_giao_dich
        from TaiKhoan as tk
        join GiaoDich as gd on tk.id = gd.tai_khoan_id
        where ma_tk = matk AND gd.trang_thai = 'SUCCESS';
end;
$$;
--test procedure thong_tin_tai_khoan
call thong_tin_tai_khoan('TK000001',null,null,null);

--2.2. Procedure Trả lãi định kỳ (tra_lai_dinh_ky)
create or replace procedure tra_lai_dinh_ky(
    muc_lai_suat numeric
)
language plpgsql
as $$
begin
    --kiem tra lai suat
    if muc_lai_suat <= 0 then
        raise exception 'mức lãi suất ko hợp lệ';
    end if;

    --Sử dụng câu lệnh UPDATE Set-based (không dùng vòng lặp) để tối ưu hiệu suất
    -- cho 3 triệu records.
    with ds_cap_nhat as(
        update TaiKhoan set so_du = so_du + (so_du * muc_lai_suat)
        where trang_thai = 'ACTIVE' AND loai_tk = 'THUONG'
        returning
               id, so_du, so_du * muc_lai_suat / (1 + muc_lai_suat) as tienlai
    )

    insert into GiaoDich(ma_gd,tai_khoan_id,loai_gd,so_tien,tai_khoan_doi_tac,noi_dung,trang_thai)
    select
        'GD' || LPAD((ROW_NUMBER() OVER())::TEXT,8,'0') || EXTRACT(EPOCH FROM clock_timestamp())::BIGINT,
        id,
        'TRA_LAI',
        tienlai,
        null,
        'Trả lãi định kỳ',
        'SUCCESS'
    from ds_cap_nhat;

    -- đồng bộ tổng số dư khách hàng
    update KhachHang as kh set so_du_tong = (
            select SUM(so_du)
            from TaiKhoan as tk
            where kh.id = tk.khach_hang_id
        );
end;
$$;

-- test procedure tra_lai_dinh_ky
call tra_lai_dinh_ky(0.005);
SELECT ma_kh,so_du_tong
FROM KhachHang
LIMIT 5;

--3.1. Procedure Phân hạng khách hàng định kỳ
create or replace procedure phan_hang_khach_hang()
language plpgsql
as $$
begin
    update KhachHang set trang_thai =
    CASE
        when so_du_tong >= 1000000000 then 'VIP'
        when so_du_tong >= 100000000 then 'GOLD'
        when so_du_tong >= 10000000 then 'SILVER'
        else 'STANDARD'
    END;
end;
$$;
--test
CALL phan_hang_khach_hang();
SELECT ma_kh,so_du_tong,trang_thai
FROM KhachHang
ORDER BY so_du_tong DESC;

--4.1. Procedure Khóa tài khoản "ngủ đông" (khoa_tk_ngu_dong)
create or replace procedure khoa_tk_ngu_dong(
    p_so_thang int
)
language plpgsql
as $$
    declare
        v_so_dong int;
begin
    loop

        --lọc các tài khoản còn active và ko giao dịch trong p tháng
        with ds as(
            select tk.id
            from TaiKhoan as tk
            where tk.trang_thai = 'ACTIVE'
            AND NOT EXISTS(
                select 1
                from GiaoDich gd
                where gd.tai_khoan_id = tk.id
                and gd.created_at >= NOW() - (p_so_thang || 'months') :: interval
            )
            limit 1000
        )

        --cập nhaajt
        update TaiKhoan
        set trang_thai = 'INACTIVE'
        where id in(
            select id from ds
            );

        get diagnostics v_so_dong = ROW_COUNT;
        exit when v_so_dong = 0;
        PERFORM pg_sleep(0.1);
    end loop;
end;
$$;
--test
CALL khoa_tk_ngu_dong(3);
SELECT ma_tk,trang_thai
FROM TaiKhoan
WHERE trang_thai='INACTIVE';

--5.1. Procedure Ghi log lỗi (ghi_log_loi)
create or replace procedure ghi_log_loi(
    p_procedure_name varchar(100),
    p_error_message text
)
language plpgsql
as $$
begin
    INSERT INTO Error_Logs(procedure_name,error_message)
    VALUES(p_procedure_name,p_error_message);
end;
$$;
--test
call ghi_log_loi('rut_tien','số dư không đủ');
select * from Error_Logs;

--5.2. Procedure Gửi tiền an toàn (gui_tien_an_toan)
create or replace procedure gui_tien_an_toan(
    p_ma_tk VARCHAR(20),
    p_so_tien DECIMAL(15,2)
)
language plpgsql
as $$
    declare
        v_id int;
        v_so_du DECIMAL(15,2);
        v_trang_thai VARCHAR(20);
begin

        --lấy thông tin tk
        select tk.id,tk.so_du,tk.trang_thai
        into v_id,v_so_du,v_trang_thai
        from TaiKhoan as tk
        where ma_tk = p_ma_tk;

        --kiểm tra tài khoản
        if not found then raise exception 'tài khoản không tồn tại';
        end if;
        --kiểm tra traạng thái
        if v_trang_thai <> 'ACTIVE' then
            raise exception 'tài khoản đã bị khóa';
        end if;
        --kiểm tra số tiền gửi
        if p_so_tien <= 0 then
            raise exception 'số tiền gửi không hợp lệ';
        end if;
        --cập nhật số dư
        update TaiKhoan set so_du = so_du + p_so_tien
        where id = v_id;
        --đồng bộ tổng số dư khách hàng
        update KhachHang as kh set so_du_tong = (
            select COALESCE(SUM(so_du),0)
            from TaiKhoan as tk
            where tk.khach_hang_id = kh.id
            ) where kh.id = (
                select khach_hang_id
                from TaiKhoan
                where id = v_id
            );
        --ghi giao dịch
        insert into GiaoDich (ma_gd,tai_khoan_id,loai_gd,so_tien,noi_dung,trang_thai)
        values ('GD' || EXTRACT(EPOCH FROM clock_timestamp())::BIGINT || v_id,
                v_id,
                'GUI_TIEN',
                p_so_tien,
                'Gửi tiền',
                'SUCCESS');
    EXCEPTION
        WHEN OTHERS THEN
            RAISE NOTICE 'Lỗi: %', SQLERRM;
            CALL ghi_log_loi('gui_tien_an_toan',SQLERRM);
            RAISE;

end;
$$;
--test
CALL gui_tien_an_toan('TK000001',500000000);
select * from TaiKhoan where ma_tk='TK000001';


















