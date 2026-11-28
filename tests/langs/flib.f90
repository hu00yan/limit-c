! Fortran side of tests/langs: bind(c) procedures, array syntax, Fortran I/O.
module fstuff
  use iso_c_binding
  implicit none
  interface
    function c_square(x) bind(c, name="c_square") result(r)
      import :: c_long
      integer(c_long), value :: x
      integer(c_long) :: r
    end function
  end interface
contains
  function f_axpy_sum(n, a, x, y) bind(c, name="f_axpy_sum") result(s)
    integer(c_int), value :: n
    real(c_double), value :: a
    real(c_double), intent(in) :: x(n)
    real(c_double), intent(inout) :: y(n)
    real(c_double) :: s
    y = a * x + y
    s = sum(y)
  end function
  function f_calls_c(x) bind(c, name="f_calls_c") result(r)
    integer(c_long), value :: x
    integer(c_long) :: r
    r = c_square(x) + 1
  end function
  subroutine f_report(n) bind(c, name="f_report")
    integer(c_int), value :: n
    write(*, '(A,I0,A,F8.3)') 'fortran: n=', n, ' sqrt=', sqrt(real(n, c_double))
  end subroutine
  function f_scale(x) bind(c, name="f_scale") result(r)
    real(c_float), value :: x
    real(c_float) :: r
    r = x * 1.5 + 0.25
  end function
end module
