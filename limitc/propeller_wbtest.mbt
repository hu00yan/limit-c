///|
let bbmap_text : String =
  #|BBAddrMap [
  #|  Function {
  #|    At: 0x1000
  #|    Name: f
  #|    BB Ranges [
  #|      {
  #|        Base Address: 0x1000
  #|        BB Entries [
  #|          {
  #|            ID: 0
  #|            Offset: 0x0
  #|            Size: 0x10
  #|          }
  #|          {
  #|            ID: 1
  #|            Offset: 0x10
  #|            Size: 0x10
  #|          }
  #|          {
  #|            ID: 2
  #|            Offset: 0x20
  #|            Size: 0x10
  #|          }
  #|          {
  #|            ID: 3
  #|            Offset: 0x30
  #|            Size: 0x10
  #|          }
  #|        ]
  #|      }
  #|    ]
  #|  }
  #|  Function {
  #|    At: 0x2000
  #|    Name: g
  #|    BB Ranges [
  #|      {
  #|        Base Address: 0x2000
  #|        BB Entries [
  #|          {
  #|            ID: 0
  #|            Offset: 0x0
  #|            Size: 0x8
  #|          }
  #|        ]
  #|      }
  #|    ]
  #|  }
  #|]

///|
test "propeller: bolt fdata -> clusters, cold block left out" {
  let fs = parse_bb_addr_map(bbmap_text)
  inspect(fs.length(), content="2")
  // entry 10x; 0 -> 2 (taken, hot), 2 -> 1 (fall... jump back), block 3 never runs
  apply_fdata(
    fs,
    (
      #|0 [unknown] 0 1 f 0 0 10
      #|1 f e 1 f 20 0 10
      #|1 f 2e 1 f 10 0 10
      #|1 g 4 1 g 0 0 1
    ),
  )
  let (cc, ld) = propeller_profiles(fs)
  inspect(
    cc,
    content=(
      #|v1
      #|f f
      #|c 0 2 1
      #|f g
      #|c 0
      #|
    ),
  )
  inspect(
    ld,
    content=(
      #|f
      #|g
      #|
    ),
  )
}

///|
test "propeller: perf LBR brstack -> clusters" {
  let fs = parse_bb_addr_map(bbmap_text)
  // newest first: 0x102e->0x1010 then (older) 0x100e->0x1020
  apply_brstack(
    fs, " 0x102e/0x1010/P/-/-/1  0x100e/0x1020/P/-/-/1\n 0x102e/0x1010/P/-/-/1  0x100e/0x1020/P/-/-/1\n",
  )
  let (cc, _) = propeller_profiles(fs)
  inspect(
    cc,
    content=(
      #|v1
      #|f f
      #|c 0 2 1
      #|
    ),
  )
}
