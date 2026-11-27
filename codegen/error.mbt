///|
#derive(Show)
pub suberror CodeGenError {
  Unimplemented(String)
  IllegalLLVMUsage(String)
  SemanticError(String)
}
