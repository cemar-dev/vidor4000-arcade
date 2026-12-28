-- Z80 (core T80) con porte semplici, da usare nei moduli Verilog
library ieee;
use ieee.std_logic_1164.all;

entity CPU_Z80 is
    port (
        iCLK    : in  std_logic;
        iEN     : in  std_logic;                     -- un ciclo di Z80
        iRESETn : in  std_logic;
        iINTn   : in  std_logic;
        iDATA   : in  std_logic_vector(7 downto 0);
        oDATA   : out std_logic_vector(7 downto 0);
        oADDR   : out std_logic_vector(15 downto 0);
        oM1n    : out std_logic;
        oMREQn  : out std_logic;
        oIORQn  : out std_logic;
        oWRn    : out std_logic;
        oRFSHn  : out std_logic                      -- indirizzo di rinfresco
    );
end entity;

architecture rtl of CPU_Z80 is
begin
    cpu : entity work.T80sed
        port map (
            RESET_n => iRESETn,
            CLK_n   => iCLK,
            CLKEN   => iEN,
            WAIT_n  => '1',
            INT_n   => iINTn,
            NMI_n   => '1',
            BUSRQ_n => '1',
            M1_n    => oM1n,
            MREQ_n  => oMREQn,
            IORQ_n  => oIORQn,
            RD_n    => open,
            WR_n    => oWRn,
            RFSH_n  => oRFSHn,
            HALT_n  => open,
            BUSAK_n => open,
            A       => oADDR,
            DI      => iDATA,
            DO      => oDATA
        );
end architecture;
